"""Add CarPlay capture and touch to the disposable glide-pairing build tree."""
from pathlib import Path

patches = Path(__file__).resolve().parents[1] / 'Patches'
src = Path('Rust/DeviceHubFFI/src')


def edit(path, changes):
    text = path.read_text()
    for before, after, count in changes:
        if text.count(before) != count:
            raise SystemExit(f'Unexpected {path.name}: {before.strip().splitlines()[0]}')
        text = text.replace(before, after)
    return text


# Route the existing contact state machine, including its cleanup path, to a
# selectable surface. The default remains the phone's own touchscreen.
hid = Path('Vendor/idevice/idevice/src/services/core_device/hid.rs')
hid.write_text(edit(hid, [
    ('    touch: TouchState,\n', '    touch: TouchState,\n    touch_service: u64,\n', 1),
    ('            touch: TouchState::default(),\n',
     '            touch: TouchState::default(),\n            touch_service: DIGITIZER_SURFACE_MAIN_TOUCHSCREEN,\n', 2),
    ('            DIGITIZER_SURFACE_MAIN_TOUCHSCREEN,\n            build_touchscreen_report(',
     '            self.touch_service,\n            build_touchscreen_report(', 1),
    # A keyboard named for a display only types there.
    ('fn build_create_keyboard_service_request(config: &KeyboardServiceConfiguration) -> Dictionary {\n',
     '''fn build_create_keyboard_service_request(config: &KeyboardServiceConfiguration) -> Dictionary {
    build_keyboard_request(config, None)
}

fn build_keyboard_request(config: &KeyboardServiceConfiguration, display: Option<&str>) -> Dictionary {
''', 1),
    ('''    properties.insert(
        "_CoreDevice_codablePropertyStorage".into(),
        XPCObject::Dictionary(storage),
    );
    properties.insert("_ServiceID".into(), service_id);
''', '''    if let Some(display) = display {
        storage.insert("displayUUID".into(), codable_value("string", XPCObject::String(display.into())));
        properties.insert("displayUUID".into(), XPCObject::String(display.into()));
    }
    properties.insert(
        "_CoreDevice_codablePropertyStorage".into(),
        XPCObject::Dictionary(storage),
    );
    properties.insert("_ServiceID".into(), service_id);
''', 1),
]) + (patches / 'carplay-touch.rs').read_text())

protocol = src / 'protocol.rs'
text = edit(protocol, [
    ('''    emitter: &EventEmitter,
) -> Result<crate::png::PngDimensions, PublicFailure> {
    let screenshot = stage(''', '''    emitter: &EventEmitter,
    display: Option<&str>,
) -> Result<crate::png::PngDimensions, PublicFailure> {
    let screenshot = stage(''', 1),
    ('take_screenshot(None, ImageFormat::Png)', 'take_screenshot(display, ImageFormat::Png)', 1),
    ('read_probe_frame(&mut screenshot_client, emitter).await',
     'read_probe_frame(&mut screenshot_client, emitter, None).await', 1),
    ("""    let result = 'probe: loop {
        let capture = async {
            // Reuse the service between frames. Reconnect if iOS closes it.
            let dimensions = match read_probe_frame(&mut screen, emitter).await {
                Ok(frame) => frame,
                Err(_) => {
                    screen = open_screenshot_service(readiness, adapter, handshake).await?;
                    read_probe_frame(&mut screen, emitter).await?
                }
            };
""", """    let mut car = carplay::Screen::default();
    let result = 'probe: loop {
        let on_car = carplay::selected();
        if let Some(display) = car.display().filter(|_| on_car && car.needs_surface()).map(str::to_owned) {
            let surface = tokio::time::timeout(Duration::from_secs(2),
                universal_hid.create_touchscreen(carplay::next_surface(), &display)).await;
            // Typing is optional. Touch keeps working if iOS refuses the keyboard.
            let keyboard = tokio::time::timeout(Duration::from_secs(2),
                universal_hid.create_display_keyboard(carplay::next_keyboard(), &display)).await;
            car.registered(surface.ok().and_then(Result::ok), keyboard.ok().and_then(Result::ok));
            // iOS needs a moment to match the new surface to its display.
            tokio::time::sleep(Duration::from_millis(300)).await;
        }
        let car_state = &car;
        let capture = async {
            let display = car_state.display().filter(|_| on_car);
            // Without a name, iOS would return the phone's own screen.
            if on_car && display.is_none() {
                car_state.unlisted();
                tokio::time::sleep(Duration::from_millis(500)).await;
                return Ok(());
            }
            // Reuse the service between frames. Reconnect if iOS closes it.
            let dimensions = match read_probe_frame(&mut screen, emitter, display).await {
                Ok(frame) => frame,
                Err(_) if on_car => {
                    // CarPlay can disconnect and return. Keep the paired session,
                    // publish nothing, and never substitute the phone's screen.
                    car_state.missing();
                    screen = open_screenshot_service(readiness, adapter, handshake).await?;
                    tokio::time::sleep(Duration::from_millis(500)).await;
                    return Ok(());
                }
                Err(_) => {
                    screen = open_screenshot_service(readiness, adapter, handshake).await?;
                    read_probe_frame(&mut screen, emitter, None).await?
                }
            };
""", 1),
    # A phone lying sideways must not swap CarPlay's width and height.
    ('            update_geometry_orientation(&mut geometry, &initial_orientation)?;\n            emitter.display_geometry(geometry)?;',
     '''            update_geometry_orientation(&mut geometry, &initial_orientation)?;
            if on_car {
                geometry.orientation = DhOrientation::Portrait as u32;
                geometry.non_flat_orientation = DhOrientation::Portrait as u32;
            }
            emitter.display_geometry(geometry)?;''', 1),
    ('            emitter.phase(DhConnectionPhase::Ready, DhSessionState::Connected)?;\n            tokio::time::sleep(Duration::from_millis(65)).await;',
     '            if on_car { car_state.captured(); }\n            emitter.phase(DhConnectionPhase::Ready, DhSessionState::Connected)?;\n            tokio::time::sleep(Duration::from_millis(65)).await;', 1),
    ('''                    if let Err(failure) = handle_control_command(command, None, 0,
                        &mut universal_hid, keyboard_service_id, &mut indigo_hid,''',
     '''                    // The Home button always reaches the phone, never CarPlay.
                    if carplay::selected() && matches!(command, ControlCommand::HardwareButton(_)) { continue; }
                    // Drop keys CarPlay can't take instead of typing on the phone.
                    let car_keyboard = car_state.keyboard();
                    if carplay::selected() && car_keyboard.is_none() &&
                        matches!(command, ControlCommand::Keyboard(_)) { continue; }
                    let keyboard = car_keyboard.unwrap_or(keyboard_service_id);
                    if let ControlCommand::Touch(intent) = &command {
                        let contact = match intent {
                            TouchIntent::Tap { .. } => carplay::Contact::Tap,
                            TouchIntent::Down { .. } => carplay::Contact::Down,
                            TouchIntent::Move { .. } => carplay::Contact::Move,
                            TouchIntent::Up { .. } | TouchIntent::Cancel => carplay::Contact::End,
                        };
                        match car_state.route(contact) {
                            carplay::Route::Phone => universal_hid.set_touch_service(None),
                            carplay::Route::Car(id) => universal_hid.set_touch_service(Some(id)),
                            carplay::Route::Current => {}
                            carplay::Route::Drop => continue,
                        }
                    }
                    if let Err(failure) = handle_control_command(command, None, 0,
                        &mut universal_hid, keyboard, &mut indigo_hid,''', 1),
])
protocol.write_text(text + '\ninclude!("carplay.rs");\n')
(src / 'carplay.rs').write_bytes((patches / 'carplay.rs').read_bytes())
