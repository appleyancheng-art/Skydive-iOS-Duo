// CarPlay is a second display with its own touchscreen. One session drives one
// display. If CarPlay goes away, drop input rather than touch the phone instead.
mod carplay {
    use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU64, Ordering::SeqCst};

    /// The name iOS gives the CarPlay screen, used for both capture and input. Every
    /// car has its own: often an identifier, "VideoStream.Main" in CarPlay Simulator.
    pub(super) fn display_name(info: &plist::Value) -> Option<String> {
        let area = |d: &plist::Dictionary| d.get("nativeSize").and_then(plist::Value::as_array)
            .map_or(0.0, |size| size.iter().filter_map(number).product());
        info.as_dictionary()?.get("displays")?.as_array()?.iter()
            .filter_map(plist::Value::as_dictionary)
            .filter(|d| d.get("primary").and_then(plist::Value::as_boolean) != Some(true))
            .filter(|d| d.get("type").and_then(plist::Value::as_dictionary).is_some_and(|t| t.contains_key("wireless")))
            .filter_map(|d| Some((area(d), d.get("uniqueId")?.as_string()?)))
            // A car can add a smaller screen behind the steering wheel.
            .max_by(|a, b| a.0.total_cmp(&b.0))
            .map(|(_, name)| name.to_owned())
    }

    fn number(value: &plist::Value) -> Option<f64> {
        value.as_real().or_else(|| value.as_signed_integer().map(|n| n as f64))
    }

    // Low byte is a display slot. iOS matches on the display name, so any unused
    // slot works; stay clear of the phone's own touchscreen at 0x101.
    const FIRST_SURFACE: u64 = 0x1F0;
    const SURFACES: u64 = 16;

    // Keyboards need their own identifiers, clear of the phone's.
    const FIRST_KEYBOARD: u64 = 0x510;

    static SELECTED: AtomicBool = AtomicBool::new(false);
    static STATUS: AtomicI32 = AtomicI32::new(0);
    static CREATED: AtomicU64 = AtomicU64::new(0);

    /// Choose the display for the active paired session.
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_carplay_select(on: bool) {
        STATUS.store(0, SeqCst);
        SELECTED.store(on, SeqCst);
    }

    /// Zero waiting, one receiving CarPlay images, negative not connected.
    #[unsafe(no_mangle)]
    pub extern "C" fn skydive_carplay_status() -> i32 { STATUS.load(SeqCst) }

    pub(super) fn selected() -> bool { SELECTED.load(SeqCst) }

    pub(super) fn next_surface() -> u64 {
        FIRST_SURFACE + CREATED.fetch_add(1, SeqCst) % SURFACES
    }

    pub(super) fn next_keyboard() -> u64 {
        FIRST_KEYBOARD + CREATED.fetch_add(1, SeqCst) % SURFACES
    }

    #[derive(Clone, Copy, PartialEq, Eq, Debug)]
    pub(super) enum Contact { Tap, Down, Move, End }

    #[derive(Clone, Copy, PartialEq, Eq, Debug)]
    pub(super) enum Route { Phone, Car(u64), Current, Drop }

    #[derive(Default)]
    pub(super) struct Screen {
        display: Option<String>,
        surface: Option<u64>,
        keyboard: Option<u64>,
        stale: AtomicBool,
        dropping: AtomicBool,
    }

    impl Screen {
        /// Look again after CarPlay went away: it can come back in another car.
        pub(super) fn needs_display(&self) -> bool {
            self.display.is_none() || STATUS.load(SeqCst) < 0
        }

        /// A failed look keeps the last name. Input made for another name is useless.
        pub(super) fn found(&mut self, display: Option<String>) {
            if display.is_none() || display == self.display { return; }
            self.display = display;
            self.surface = None;
            self.keyboard = None;
        }

        pub(super) fn display(&self) -> Option<&str> { self.display.as_deref() }

        /// A reconnected CarPlay display needs a newly registered touchscreen.
        pub(super) fn needs_surface(&self) -> bool {
            self.surface.is_none() || self.stale.load(SeqCst)
        }

        pub(super) fn registered(&mut self, surface: Option<u64>, keyboard: Option<u64>) {
            self.surface = surface;
            self.keyboard = keyboard;
            self.stale.store(false, SeqCst);
        }

        pub(super) fn captured(&self) {
            if !selected() { return; }
            if STATUS.swap(1, SeqCst) < 0 { self.stale.store(true, SeqCst); }
        }

        pub(super) fn missing(&self) {
            if selected() { STATUS.store(-1, SeqCst); }
        }

        /// iOS lists no CarPlay screen, as opposed to one that gives no images.
        pub(super) fn unlisted(&self) {
            if selected() { STATUS.store(-2, SeqCst); }
        }

        /// CarPlay's own keyboard, or nothing while CarPlay can't take keys.
        /// Never substitute the phone's: a key there could send a message.
        pub(super) fn keyboard(&self) -> Option<u64> {
            let ready = selected() && STATUS.load(SeqCst) == 1 && !self.stale.load(SeqCst);
            self.keyboard.filter(|_| ready)
        }

        /// Choose a display when a contact starts and keep it until the lift.
        pub(super) fn route(&self, contact: Contact) -> Route {
            match contact {
                Contact::Move if self.dropping.load(SeqCst) => return Route::Drop,
                Contact::End if self.dropping.load(SeqCst) => {
                    self.dropping.store(false, SeqCst);
                    return Route::Drop;
                }
                Contact::Move | Contact::End => return Route::Current,
                Contact::Tap | Contact::Down => self.dropping.store(false, SeqCst),
            }
            if !selected() { return Route::Phone; }
            match self.surface {
                Some(id) if STATUS.load(SeqCst) == 1 && !self.stale.load(SeqCst) => Route::Car(id),
                _ => {
                    self.dropping.store(contact == Contact::Down, SeqCst);
                    Route::Drop
                }
            }
        }
    }

    #[cfg(test)]
    #[test]
    fn input_never_falls_back_to_the_phone() {
        let mut screen = Screen::default();
        assert_eq!(screen.route(Contact::Tap), Route::Phone);
        screen.captured();
        assert_eq!(skydive_carplay_status(), 0);

        skydive_carplay_select(true);
        assert!(screen.needs_surface());
        assert_eq!(screen.route(Contact::Tap), Route::Drop);
        screen.registered(Some(FIRST_SURFACE), Some(FIRST_KEYBOARD));
        assert_eq!(screen.keyboard(), None);
        assert_eq!(screen.route(Contact::Down), Route::Drop);
        screen.captured();
        // The rest of a dropped contact is dropped, even once CarPlay is ready.
        assert_eq!(screen.route(Contact::Move), Route::Drop);
        assert_eq!(screen.route(Contact::End), Route::Drop);
        assert_eq!(screen.route(Contact::Down), Route::Car(FIRST_SURFACE));

        // A contact already down finishes where it started.
        assert_eq!(screen.keyboard(), Some(FIRST_KEYBOARD));
        screen.missing();
        assert_eq!(skydive_carplay_status(), -1);
        assert_eq!(screen.keyboard(), None);
        assert_eq!(screen.route(Contact::Move), Route::Current);
        assert_eq!(screen.route(Contact::End), Route::Current);
        assert_eq!(screen.route(Contact::Tap), Route::Drop);

        // After a reconnect, wait for the replacement touchscreen.
        screen.captured();
        assert!(screen.needs_surface());
        assert_eq!(screen.keyboard(), None);
        assert_eq!(screen.route(Contact::Tap), Route::Drop);
        screen.registered(Some(FIRST_SURFACE + 1), None);
        assert_eq!(screen.keyboard(), None); // Touch still works without a keyboard.
        assert!(!screen.needs_surface());
        assert_eq!(screen.route(Contact::Tap), Route::Car(FIRST_SURFACE + 1));

        screen.registered(Some(FIRST_SURFACE + 1), Some(FIRST_KEYBOARD));
        assert_eq!(screen.keyboard(), Some(FIRST_KEYBOARD));
        skydive_carplay_select(false);
        assert_eq!(screen.keyboard(), None);
        assert_eq!(skydive_carplay_status(), 0);
        assert_eq!(screen.route(Contact::Tap), Route::Phone);
        let first = next_surface();
        assert_ne!(first, next_surface());
        assert!((0..40).all(|_| (0x1F0..0x200).contains(&next_surface())));
    }

    #[cfg(test)]
    #[test]
    fn finds_the_screen_of_any_car() {
        use plist::{Dictionary, Value};
        let display = |primary: bool, kind: &str, name: Option<&str>, size: [i64; 2]| {
            let mut d = Dictionary::new();
            d.insert("primary".into(), primary.into());
            d.insert("type".into(), Value::Dictionary(Dictionary::from_iter([(kind.to_string(), Value::Dictionary(Dictionary::new()))])));
            d.insert("nativeSize".into(), Value::Array(size.map(Value::from).to_vec()));
            if let Some(name) = name { d.insert("uniqueId".into(), name.into()); }
            Value::Dictionary(d)
        };
        let info = |displays| Value::Dictionary(Dictionary::from_iter([("displays".to_string(), Value::Array(displays))]));
        let phone = || display(true, "integrated", None, [1320, 2868]);
        let car = "00000000-1111-4222-8333-444444444444";
        assert_eq!(display_name(&info(vec![phone()])), None);
        assert_eq!(display_name(&info(vec![phone(), display(false, "wireless", Some(car), [1412, 654])])).as_deref(), Some(car));
        assert_eq!(display_name(&info(vec![phone(), display(false, "wireless", Some("dials"), [800, 480]),
            display(false, "wireless", Some(car), [1412, 654]), display(false, "external", Some("tv"), [3840, 2160])])).as_deref(), Some(car));

        let mut screen = Screen::default();
        assert!(screen.needs_display() && screen.display().is_none());
        screen.found(Some("one".into()));
        screen.registered(Some(FIRST_SURFACE), None);
        screen.found(None);
        screen.found(Some("one".into()));
        assert!(!screen.needs_surface());
        screen.found(Some("two".into()));
        assert!(screen.needs_surface());
        assert_eq!(screen.display(), Some("two"));
    }
}
