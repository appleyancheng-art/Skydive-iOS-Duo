// Lend the phone's clipboard to one piece of text, then put the original back.
// The app sends Command-V between the two. Text is never logged or stored.
mod clipboard_paste {
    use std::sync::Mutex;
    use zeroize::Zeroize;
    use idevice::core_device::PasteboardPayload;
    use std::time::Duration;

    use idevice::core_device::{
        DataInclusionPolicy, GENERAL_PASTEBOARD, PasteboardServiceClient, PasteboardSnapshot,
    };
    use idevice::{IdeviceError, ReadWrite, RsdService};
    use tokio::{sync::Notify, time::timeout};

    type Client = PasteboardServiceClient<Box<dyn ReadWrite>>;
    static WAKE: Notify = Notify::const_new();

    const PENDING: i32 = 0;
    const READY: i32 = 1;
    const RESTORED: i32 = 2;
    const UNAVAILABLE: i32 = -1;
    /// The original could not be read, so the clipboard was left alone.
    const UNREADABLE: i32 = -2;
    const NOT_RESTORED: i32 = -3;

    const MAX_BYTES: usize = 16_000;
    const CALL: Duration = Duration::from_secs(4);
    /// Apps read the clipboard while handling the key. Allow a slow one to finish.
    const SETTLE: Duration = Duration::from_millis(700);
    /// Restore even if the app never reports back.
    const ABANDONED: Duration = Duration::from_secs(3);

    struct Request {
        id: u64,
        text: Option<String>,
        status: i32,
        finished: Option<bool>,
    }
    static SLOT: Mutex<(bool, u64, Option<Request>)> = Mutex::new((false, 0, None));
    /// The user's clipboard while it is on loan, with the count our text produced.
    /// It outlives a dropped session so the next one can still give it back.
    static LOAN: Mutex<Option<(PasteboardSnapshot, Option<i64>)>> = Mutex::new(None);

    struct Owner;
    impl Owner {
        fn register() -> Option<Self> {
            let mut slot = SLOT.lock().ok()?;
            if slot.0 { return None; }
            slot.0 = true;
            slot.2 = None;
            Some(Self)
        }

        fn next(&self) -> Option<(u64, String)> {
            let mut slot = SLOT.lock().ok()?;
            let r = slot.2.as_mut()?;
            Some((r.id, r.text.take()?))
        }
    }
    impl Drop for Owner {
        fn drop(&mut self) {
            if let Ok(mut slot) = SLOT.lock() {
                slot.0 = false;
                slot.2 = None;
            }
        }
    }

    /// Queue UTF-8 text. Zero means no session can take it or one is still running.
    ///
    /// # Safety
    /// `bytes` must point to `count` readable bytes for the duration of the call.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn skydive_paste_begin(bytes: *const u8, count: usize) -> u64 {
        if bytes.is_null() || count == 0 || count > MAX_BYTES { return 0; }
        let Ok(text) = std::str::from_utf8(unsafe { std::slice::from_raw_parts(bytes, count) }) else {
            return 0;
        };
        let Ok(mut slot) = SLOT.lock() else { return 0 };
        let busy = slot.2.as_ref().is_some_and(|r| matches!(r.status, PENDING | READY));
        if !slot.0 || busy { return 0; }
        slot.1 = slot.1.wrapping_add(1).max(1);
        slot.2 = Some(Request { id: slot.1, text: Some(text.into()), status: PENDING, finished: None });
        WAKE.notify_one();
        slot.1
    }

    /// Zero pending, one ready for Command-V, two restored, negative failed.
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_paste_poll(id: u64) -> i32 {
        let Ok(slot) = SLOT.lock() else { return UNAVAILABLE };
        slot.2.as_ref().filter(|r| r.id == id).map_or(UNAVAILABLE, |r| r.status)
    }

    /// Report whether Command-V was sent. The original clipboard then returns.
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_paste_finish(id: u64, sent: bool) {
        if let Ok(mut slot) = SLOT.lock() {
            if let Some(r) = slot.2.as_mut().filter(|r| r.id == id) {
                // A request cancelled before pickup must never reach the clipboard.
                if r.text.take().is_some() { r.status = UNAVAILABLE; }
                r.finished.get_or_insert(sent);
            }
        }
        WAKE.notify_one();
    }

    /// Whether this phone exposes its clipboard to the active session.
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_paste_available() -> bool {
        SLOT.lock().is_ok_and(|slot| slot.0)
    }

    fn report(id: u64, status: i32) {
        if let Ok(mut slot) = SLOT.lock() {
            if let Some(r) = slot.2.as_mut().filter(|r| r.id == id) { r.status = status; }
        }
    }

    fn finished(id: u64) -> Option<bool> {
        SLOT.lock().ok()?.2.as_ref().filter(|r| r.id == id).and_then(|r| r.finished)
    }

    async fn call<T>(work: impl Future<Output = Result<T, IdeviceError>>) -> Option<T> {
        timeout(CALL, work).await.ok().and_then(Result::ok)
    }

    async fn count(client: &mut Client) -> Option<Option<i64>> {
        call(client.get_with_policy(GENERAL_PASTEBOARD, DataInclusionPolicy::AllPromised))
            .await.map(|s| s.change_count)
    }

    // Never restore a snapshot over a later copy, even when the counter is missing.
    fn should_restore(ours: Option<i64>, now: Option<i64>) -> bool {
        ours.is_some() && ours == now
    }
    #[test] fn restore_only_known_own_copy() {
        assert!(!should_restore(None, None));
        assert!(!should_restore(Some(8), None));
        assert!(!should_restore(Some(8), Some(9)));
        assert!(should_restore(Some(8), Some(8)));
    }
    #[test] fn newer_change_counters_never_restore() {
        for saved in 0..64 {
            for now in 0..64 {
                assert_eq!(should_restore(Some(saved),Some(now)), saved==now);
            }
        }
    }
    /// Give back a loan unless the user has copied something newer.
    async fn repay(client: &mut Client) -> bool {
        let Some((original, ours)) = LOAN.lock().ok().and_then(|l| l.clone()) else { return true };
        let Some(now) = count(client).await else { return false };
        if should_restore(ours,now) {
            if call(client.restore(&original, GENERAL_PASTEBOARD)).await.is_none() { return false; }
        }
        if let Ok(mut loan) = LOAN.lock() { *loan = None; }
        true
    }

    fn matches(mut snap: PasteboardSnapshot, expected: &str) -> bool {
        let mut found = false;
        let mut ok = snap.items.len() == 1 && snap.pasteboard_name.as_deref().is_none_or(|n| n == GENERAL_PASTEBOARD);
        for item in &mut snap.items {
            for entry in &mut item.data {
                let plain = matches!(entry.uti.as_str(), "public.utf8-plain-text" | "public.plain-text" | "public.text");
                if let PasteboardPayload::Inline(bytes) = &mut entry.payload {
                    if plain { found = true; ok &= bytes.as_slice() == expected.as_bytes(); }
                    bytes.zeroize();
                }
            }
        }
        ok && found
    }
    // Use the exact bytes verified by Duo before exposing a ready status.
    async fn lend(client: &mut Client, text: &str) -> bool {
        let Some(original) = call(client.get(GENERAL_PASTEBOARD)).await else { return false };
        if original.change_count.is_none() || !original.promised_items().is_empty() || original.items.iter().any(|i|
            i.data.is_empty() || i.types.iter().any(|t| !i.data.iter().any(|d| &d.uti == t))) {return false;}
        let before = original.change_count;
        if call(client.set_text(text, GENERAL_PASTEBOARD)).await.is_none() { return false; }
        let Some(readback) = call(client.get(GENERAL_PASTEBOARD)).await else { return false };
        let ours = readback.change_count;
        if !matches(readback, text) { return false; }
        // A changed item or unavailable version must never be overwritten on cleanup.
        if !before.zip(ours).is_some_and(|(a,b)| b > a) {
            return false;
        }
        if let Ok(mut loan) = LOAN.lock() {
            *loan = Some((original, ours));
            return true;
        }
        false
    }
    pub(super) async fn serve(mut adapter: super::tcp::handle::AdapterHandle,
                              mut handshake: super::RsdHandshake) {
        if super::require_prepared_service(&handshake, &Client::rsd_service_name()).is_err() {
            return std::future::pending().await;
        }
        let Some(owner) = Owner::register() else { return std::future::pending().await };
        let mut client: Option<Client> = None;
        loop {
            // An interrupted stream can hold a stale reply, so never reuse one.
            if client.is_none() {
                client = call(Client::connect_rsd(&mut adapter, &mut handshake)).await;
            }
            if let Some(active) = client.as_mut() {
                if !repay(active).await { client = None; }
            }
            WAKE.notified().await;
            let Some((id, mut text)) = owner.next() else { continue };
            if client.is_none() {
                client = call(Client::connect_rsd(&mut adapter, &mut handshake)).await;
            }
            let Some(active) = client.as_mut() else { report(id, UNAVAILABLE); continue };
            // An earlier loan must be settled before this text replaces it.
            if !repay(active).await || finished(id).is_some() || !lend(active, &text).await {
                client = None;
                report(id, UNREADABLE);
                continue;
            }
            text.zeroize();
            report(id, READY);
            let sent = timeout(ABANDONED, async {
                loop {
                    if let Some(sent) = finished(id) { return sent; }
                    WAKE.notified().await;
                }
            }).await.unwrap_or(true);
            if sent { tokio::time::sleep(SETTLE).await; }
            if !repay(active).await {
                // Retry once on a fresh connection before giving up for now.
                client = call(Client::connect_rsd(&mut adapter, &mut handshake)).await;
                let repaid = match client.as_mut() { Some(c) => repay(c).await, None => false };
                if !repaid {
                    client = None;
                    report(id, NOT_RESTORED);
                    continue;
                }
            }
            report(id, RESTORED);
        }
    }
}
