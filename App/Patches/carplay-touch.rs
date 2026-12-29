
/// Input surfaces bound to one display, such as CarPlay.
impl<R: ReadWrite> UniversalHidServiceClient<R> {
    pub fn duo_surface(&self) -> u64 { self.touch_service }

    /// Send later contacts to this surface. Call only between contacts.
    pub fn set_touch_service(&mut self, service_id: Option<u64>) {
        self.touch_service = service_id.unwrap_or(DIGITIZER_SURFACE_MAIN_TOUCHSCREEN);
    }

    /// Register a touchscreen for `display`, matching the properties iOS reports
    /// for its own. Without the display name, contacts reach the phone screen.
    pub async fn create_touchscreen(
        &mut self,
        service_id: u64,
        display: &str,
    ) -> Result<u64, HidError> {
        let request = build_create_touchscreen_request(service_id, display);
        self.inner.send_object(request, true).await?;
        let response = self.inner.recv().await?;
        Ok(parse_created_keyboard_service_id(&response)?)
    }

    /// Register a keyboard whose keys only reach `display`.
    pub async fn create_display_keyboard(
        &mut self,
        service_id: u64,
        display: &str,
    ) -> Result<u64, HidError> {
        let configuration = KeyboardServiceConfiguration { service_id, ..Default::default() };
        configuration.validate()?;
        self.inner.send_object(build_keyboard_request(&configuration, Some(display)), true).await?;
        let response = self.inner.recv().await?;
        let service_id = parse_created_keyboard_service_id(&response)?;
        self.keyboards.insert(service_id, KeyboardState::default());
        Ok(service_id)
    }
}

fn build_create_touchscreen_request(service_id: u64, display: &str) -> Dictionary {
    const USAGE: i64 = 4;
    const USAGE_PAGE: i64 = 13;
    let product = format!("CoreDevice touchscreen({display})");
    let dictionary = |entries: Vec<(&str, XPCObject)>| {
        let mut result = Dictionary::new();
        for (key, value) in entries {
            result.insert(key.into(), value);
        }
        result
    };
    let int = |value: i64| codable_value("int", XPCObject::Int64(value));
    let string = |value: &str| codable_value("string", XPCObject::String(value.into()));
    let boolean = |value: bool| codable_value("bool", XPCObject::Bool(value));

    let coded_pair = dictionary(vec![
        ("DeviceUsage", int(USAGE)),
        ("DeviceUsagePage", int(USAGE_PAGE)),
    ]);
    let storage = dictionary(vec![
        ("_ServiceID", codable_value("uint", XPCObject::UInt64(service_id))),
        ("Built-In", boolean(true)),
        ("DeviceTypeHint", string("Digitizer")),
        ("PrimaryUsage", int(USAGE)),
        ("PrimaryUsagePage", int(USAGE_PAGE)),
        ("Product", string(&product)),
        ("Transport", string("CoreDevice")),
        ("UniversalControlVirtualService", boolean(true)),
        ("displayUUID", string(display)),
        (
            "DeviceUsagePairs",
            codable_value(
                "array",
                XPCObject::Array(vec![codable_value(
                    "dictionary",
                    XPCObject::Dictionary(coded_pair),
                )]),
            ),
        ),
    ]);
    let pair = dictionary(vec![
        ("DeviceUsage", XPCObject::Int64(USAGE)),
        ("DeviceUsagePage", XPCObject::Int64(USAGE_PAGE)),
    ]);
    let properties = dictionary(vec![
        ("_ServiceID", XPCObject::UInt64(service_id)),
        ("DeviceTypeHint", XPCObject::String("Digitizer".into())),
        ("DeviceUsagePairs", XPCObject::Array(vec![XPCObject::Dictionary(pair)])),
        ("PrimaryUsage", XPCObject::UInt64(USAGE as u64)),
        ("PrimaryUsagePage", XPCObject::UInt64(USAGE_PAGE as u64)),
        ("Product", XPCObject::String(product)),
        ("UniversalControlBuiltIn", XPCObject::Bool(true)),
        ("displayUUID", XPCObject::String(display.into())),
        ("_CoreDevice_codablePropertyStorage", XPCObject::Dictionary(storage)),
    ]);
    let create = dictionary(vec![("_0", XPCObject::Dictionary(properties))]);
    universal_hid_request(dictionary(vec![("createService", XPCObject::Dictionary(create))]))
}
