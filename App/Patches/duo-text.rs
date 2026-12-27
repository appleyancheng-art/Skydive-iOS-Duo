// Build 81. One transient, verified text write on the current paired screenshot session.
// No general clipboard reader is exported. No prior clipboard fetch, history or auto-paste.
mod duo_text {
    use std::sync::Mutex;
    use std::time::{Duration, Instant};
    use tokio::sync::{Notify, oneshot};
    use zeroize::{Zeroize, Zeroizing};
    use idevice::{RsdService, core_device::{
        DataInclusionPolicy, GENERAL_PASTEBOARD, PasteboardPayload, PasteboardServiceClient, PasteboardSnapshot,
    }};

    const LIMIT: usize = 4096;
    static WAKE: Notify = Notify::const_new();
    static SLOT: Mutex<(bool, u64, Option<Job>)> = Mutex::new((false, 0, None));
    struct Job {
        id: u64,
        text: Option<Zeroizing<String>>,
        created: Instant,
        result: i32,
        cancel: Option<oneshot::Sender<()>>,
        verified: Option<Instant>,
    }
    struct Owner;
    impl Owner {
        fn register() -> Option<Self> {
            let mut s = SLOT.lock().ok()?;
            if s.0 { return None; }
            s.0 = true;
            Some(Self)
        }
        fn take(&self) -> Option<(u64, Zeroizing<String>, oneshot::Receiver<()>)> {
            let mut s = SLOT.lock().ok()?;
            let job = s.2.as_mut()?;
            if job.result != 0 { return None; }
            let text = job.text.take()?;
            if job.created.elapsed() > Duration::from_millis(450) {
                job.result = -2;
                return None;
            }
            let (tx, rx) = oneshot::channel();
            job.cancel = Some(tx);
            Some((job.id, text, rx))
        }
        fn complete(&self, id: u64, result: i32) {
            if let Ok(mut s) = SLOT.lock() {
                if let Some(job) = s.2.as_mut().filter(|j| j.id == id && j.result == 0) {
                    job.result = result;
                    if result == 1 { job.verified = Some(Instant::now()); }
                }
            }
        }
    }
    impl Drop for Owner {
        fn drop(&mut self) {
            if let Ok(mut s) = SLOT.lock() { s.2 = None; s.0 = false; }
        }
    }
    fn valid(text: &str) -> bool {
        !text.is_empty() && text.len() <= LIMIT && !text.chars().any(|c|
            c.is_control() || matches!(c, '\u{2028}'|'\u{2029}'|'\u{202a}'..='\u{202e}'|'\u{2066}'..='\u{2069}'))
    }
    // SAFETY: the caller owns the buffer through this synchronous call only.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn skydive_text_stage(bytes: *const u8, len: usize) -> u64 {
        if bytes.is_null() || !(1..=LIMIT).contains(&len) { return 0; }
        let raw = unsafe { std::slice::from_raw_parts(bytes, len) };
        let Ok(value) = std::str::from_utf8(raw) else { return 0 };
        if !valid(value) { return 0; }
        let Ok(mut s) = SLOT.lock() else { return 0 };
        if !s.0 || s.2.is_some() { return 0; }
        s.1 = s.1.wrapping_add(1).max(1);
        s.2 = Some(Job { id: s.1, text: Some(Zeroizing::new(value.to_owned())),
            created: Instant::now(), result: 0, cancel: None, verified: None });
        WAKE.notify_one();
        s.1
    }
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_text_poll(id: u64, clear: bool) -> i32 {
        let Ok(mut s) = SLOT.lock() else { return -1 };
        let Some(job) = s.2.as_ref().filter(|j| j.id == id) else { return -1 };
        let stale = job.verified.is_some_and(|t| t.elapsed() > Duration::from_millis(160));
        let result = if stale { -2 } else { job.result };
        if clear { s.2 = None; }
        result
    }
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_text_available() -> bool {
        SLOT.lock().is_ok_and(|s| s.0)
    }

    // Validate only a bounded read-back after SET. Never paste an old value after a failed write.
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
    pub(super) async fn serve(mut adapter: super::tcp::handle::AdapterHandle, mut handshake: super::RsdHandshake) {
        if super::require_prepared_service(&handshake, &PasteboardServiceClient::rsd_service_name()).is_err() {
            return std::future::pending().await;
        }
        let Some(owner) = Owner::register() else { return std::future::pending().await };
        loop {
            WAKE.notified().await;
            let Some((id, text, mut cancelled)) = owner.take() else { continue };
            let work = async {
                let Ok(mut client) = PasteboardServiceClient::connect_rsd(&mut adapter, &mut handshake).await else { return -3 };
                if skydive_text_poll(id, false) != 0 { return -1; }
                if client.set_text(text.as_str(), GENERAL_PASTEBOARD).await.is_err() { return -4; }
                let policy = DataInclusionPolicy::Threshold((LIMIT + 1) as i64);
                match client.get_with_policy(GENERAL_PASTEBOARD, policy).await {
                    Ok(snap) => if matches(snap, text.as_str()) { 1 } else { -5 },
                    Err(_) => -5,
                }
            };
            tokio::select! {
                biased;
                _ = &mut cancelled => (),
                result = tokio::time::timeout(Duration::from_millis(1500), work) => {
                    owner.complete(id, result.unwrap_or(-2));
                }
            }
        }
    }

    #[cfg(test)]
    mod tests {
        use super::*;
        use idevice::core_device::{PasteboardEntry, PasteboardItem};
        fn stage(t:&str) -> u64 { unsafe { skydive_text_stage(t.as_ptr(), t.len()) } }
        #[test]
        fn scoped_text_never_replays() {
            assert_eq!(stage("你好"),0);
            let owner=Owner::register().unwrap();
            assert!(Owner::register().is_none());
            for bad in ["", "a\n", "a\r", "\0", "b\t", "\u{2029}", "\u{202e}hello", &"x".repeat(4097)] {
                assert_eq!(stage(bad),0);
            }
            assert_eq!(unsafe { skydive_text_stage([0xff].as_ptr(),1) },0);
            let first=stage("会议 15:30 👩🏽‍💻");
            assert_ne!(first,0);
            assert_eq!(stage("duplicate"),0);
            let (id,value,mut cancel)=owner.take().unwrap();
            assert_eq!(value.as_str(),"会议 15:30 👩🏽‍💻");
            assert!(owner.take().is_none());
            assert_eq!(skydive_text_poll(id,true),0);
            assert!(cancel.try_recv().is_err());
            let next=stage("新内容");
            assert_ne!(next,first);
            owner.complete(first,1);
            assert_eq!(skydive_text_poll(next,false),0);
            let (id,_,_rx)=owner.take().unwrap();
            owner.complete(id,1);
            assert_eq!(skydive_text_poll(next,false),1);
            SLOT.lock().unwrap().2.as_mut().unwrap().verified=Some(Instant::now()-Duration::from_secs(1));
            assert_eq!(skydive_text_poll(next,true),-2);
            let active=stage("a");
            drop(owner);
            assert_eq!(skydive_text_poll(active,false),-1);
        }
        fn snapshot(value:&str) -> PasteboardSnapshot {
            PasteboardSnapshot { pasteboard_name: Some("general".into()), change_count: Some(2),
                items:vec![PasteboardItem{ index:0, types:vec!["public.utf8-plain-text".into()],
                    data:vec![PasteboardEntry{uti:"public.utf8-plain-text".into(),
                        payload:PasteboardPayload::Inline(value.as_bytes().to_vec())}]}] }
        }
        #[test]
        fn exact_utf8_only() {
            let t="你好，Duo 81 👍";
            assert!(matches(snapshot(t),t));
            assert!(!matches(snapshot("previous"),t));
            assert!(!matches(snapshot("e\u{301}"),"é"));
            let mut empty=snapshot(t);
            empty.items.clear();
            assert!(!matches(empty,t));
            let mut other=snapshot(t);
            other.items.push(other.items[0].clone());
            assert!(!matches(other,t));
            let mut missing=snapshot(t);
            missing.items[0].data[0].payload=PasteboardPayload::Promised{size:None};
            assert!(!matches(missing,t));
        }
    }
}
