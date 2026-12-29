#![allow(dead_code)]
extern crate self as idevice;
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering::SeqCst};

/// The phone's clipboard: contents, change count.
static PHONE: Mutex<(Vec<String>, i64)> = Mutex::new((Vec::new(), 0));
static FAIL_READ: AtomicBool = AtomicBool::new(false);
static FAIL_RESTORE: AtomicBool = AtomicBool::new(false);

mod tcp {
    pub mod handle {
        pub struct AdapterHandle;
    }
}
struct RsdHandshake;
fn require_prepared_service(_: &RsdHandshake, _: &str) -> Result<(), ()> {
    Ok(())
}
pub trait ReadWrite: Send + Sync {}
pub struct IdeviceError;
pub trait RsdService {
    fn rsd_service_name() -> String;
}
mod core_device {
    use super::*;
    pub const GENERAL_PASTEBOARD: &str = "general";
    pub enum DataInclusionPolicy {
        AllPromised,
    }
    #[derive(Clone)]
    pub enum PasteboardPayload { Inline(Vec<u8>), Promised }
    #[derive(Clone)]
    pub struct Entry { pub uti:String, pub payload: PasteboardPayload }
    #[derive(Clone)]
    pub struct Item { pub data: Vec<Entry>, pub types: Vec<String>, pub fixture: String }
    impl Item {
        fn new(s:&str)->Self {
            let uti="public.utf8-plain-text".to_string();
            Self{types:vec![uti.clone()],data:vec![Entry{uti,payload:PasteboardPayload::Inline(s.as_bytes().to_vec())}],fixture:s.into()}
        }
    }
    impl PasteboardSnapshot {
        pub fn promised_items(&self) -> Vec<()> { vec![] }
    }
    #[derive(Clone)]
    pub struct PasteboardSnapshot {
        pub items: Vec<Item>, pub pasteboard_name: Option<String>,
        pub change_count: Option<i64>,
    }
    pub struct PasteboardServiceClient<R>(std::marker::PhantomData<R>);
    impl<R> RsdService for PasteboardServiceClient<R> {
        fn rsd_service_name() -> String {
            "pasteboard".into()
        }
    }
    impl<R> PasteboardServiceClient<R> {
        pub async fn connect_rsd(
            _: &mut tcp::handle::AdapterHandle,
            _: &mut RsdHandshake,
        ) -> Result<Self, IdeviceError> {
            Ok(Self(std::marker::PhantomData))
        }
        pub async fn get(&mut self, _: &str) -> Result<PasteboardSnapshot, IdeviceError> {
            if FAIL_READ.load(SeqCst) {
                std::future::pending::<()>().await;
            }
            self.get_with_policy("", DataInclusionPolicy::AllPromised).await
        }
        pub async fn get_with_policy(
            &mut self,
            _: &str,
            _: DataInclusionPolicy,
        ) -> Result<PasteboardSnapshot, IdeviceError> {
            let p = PHONE.lock().unwrap();
            Ok(PasteboardSnapshot { items: p.0.iter().map(|s| Item::new(s)).collect(), pasteboard_name:Some("general".into()), change_count: Some(p.1) })
        }
        pub async fn set_text(&mut self, text: &str, _: &str) -> Result<(), IdeviceError> {
            copy(&[text]);
            Ok(())
        }
        pub async fn restore(&mut self, s: &PasteboardSnapshot, _: &str) -> Result<(), IdeviceError> {
            if FAIL_RESTORE.load(SeqCst) {
                return Err(IdeviceError);
            }
            let mut p = PHONE.lock().unwrap();
            p.0 = s.items.iter().map(|i|i.fixture.clone()).collect();
            p.1 += 1;
            Ok(())
        }
    }
}
include!("clipboard-paste.rs");

fn copy(items: &[&str]) {
    let mut p = PHONE.lock().unwrap();
    p.0 = items.iter().map(|s| s.to_string()).collect();
    p.1 += 1;
}
fn holds(items: &[&str]) -> bool {
    PHONE.lock().unwrap().0 == items
}

#[tokio::test(start_paused = true)]
async fn lends_and_returns_the_clipboard() {
    use clipboard_paste::*;
    let begin = |s: &str| unsafe { skydive_paste_begin(s.as_ptr(), s.len()) };
    async fn step(ms: u64) {
        tokio::time::sleep(std::time::Duration::from_millis(ms)).await;
    }
    let start = || tokio::spawn(serve(tcp::handle::AdapterHandle, RsdHandshake));
    let user = ["照片", "链接"];
    copy(&user);

    // No session, empty, oversized and invalid text are all refused.
    assert_eq!(begin("early"), 0);
    let worker = start();
    step(1).await;
    assert!(skydive_paste_available());
    assert_eq!(begin(""), 0);
    assert_eq!(begin(&"a".repeat(16_001)), 0);
    assert_eq!(unsafe { skydive_paste_begin([0xffu8, 0xfe].as_ptr(), 2) }, 0);

    // The text stays until the app has had time to read it.
    let id = begin("你好 😀\n第二行");
    step(1).await;
    assert_eq!(skydive_paste_poll(id), 1);
    assert!(holds(&["你好 😀\n第二行"]));
    assert_eq!(begin("second"), 0);
    skydive_paste_finish(id, true);
    step(600).await;
    assert!(!holds(&user) && skydive_paste_poll(id) == 1);
    step(200).await;
    assert!(holds(&user) && skydive_paste_poll(id) == 2);

    // Nothing was pasted, so return it at once.
    let id = begin("cancelled");
    step(1).await;
    skydive_paste_finish(id, false);
    step(1).await;
    assert!(holds(&user) && skydive_paste_poll(id) == 2);

    // Cancelled before pickup never touches the clipboard.
    let before = PHONE.lock().unwrap().1;
    let id = begin("never");
    skydive_paste_finish(id, false);
    step(5).await;
    assert_eq!((skydive_paste_poll(id), PHONE.lock().unwrap().1), (-1, before));

    // An app that never answers still gets its clipboard back.
    let id = begin("abandoned");
    step(3_800).await;
    assert!(holds(&user) && skydive_paste_poll(id) == 2);

    // Something the user copied meanwhile wins.
    let id = begin("replaced");
    step(1).await;
    copy(&["新复制"]);
    skydive_paste_finish(id, true);
    step(800).await;
    assert!(holds(&["新复制"]) && skydive_paste_poll(id) == 2);

    // An unreadable clipboard is never overwritten.
    FAIL_READ.store(true, SeqCst);
    let id = begin("unsafe");
    step(4_100).await;
    assert!(holds(&["新复制"]) && skydive_paste_poll(id) == -2);
    FAIL_READ.store(false, SeqCst);

    // A failed return is reported and retried before the next text.
    FAIL_RESTORE.store(true, SeqCst);
    let id = begin("kept");
    step(1).await;
    skydive_paste_finish(id, true);
    step(800).await;
    assert!(holds(&["kept"]) && skydive_paste_poll(id) == -3);
    FAIL_RESTORE.store(false, SeqCst);
    let id = begin("next");
    step(1).await;
    assert!(holds(&["next"]));
    skydive_paste_finish(id, false);
    step(1).await;
    assert!(holds(&["新复制"]));

    // Losing the session mid-paste returns the clipboard on reconnection.
    let id = begin("dropped");
    step(1).await;
    assert_eq!(skydive_paste_poll(id), 1);
    worker.abort();
    let _ = worker.await;
    assert!(!skydive_paste_available() && holds(&["dropped"]));
    assert_eq!(skydive_paste_poll(id), -1);
    let worker = start();
    step(1).await;
    assert!(holds(&["新复制"]));
    worker.abort();
}
