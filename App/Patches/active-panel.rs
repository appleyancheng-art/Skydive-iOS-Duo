// Skydive Duo: choose only built-in displays of the already paired phone.
// Design reference: Kairos iOS changelog, v0.1.6 and subsequent geometry fixes.
// No screen contents or display identifiers are written to a log or persisted.
mod active_panel {
    use super::{DhDisplayGeometry, DhOrientation, Duration, PublicFailure, RsdHandshake, RsdProvider};
    use crate::png::PngDimensions;
    use idevice::core_device::CoreDeviceServiceClient;
    use plist::{Dictionary, Value};
    use tokio::time::{Instant, timeout};

    const FEATURE: &str = "com.apple.coredevice.feature.getdisplayinfo";
    const ACTION: &str = "com.apple.coredevice.action.displayinfo";

    #[derive(Debug, Clone, PartialEq, Eq)]
    pub(super) struct Panel {
        pub(super) uid: String,
        pub(super) name: String,
        pub(super) id: i64,
        pub(super) left: bool,
        pub(super) dual: bool,
    }

    // Unknown service on older devices is distinct from a known dark display.
    #[derive(Debug, PartialEq, Eq)]
    enum Reading { Unknown, Dark, Lit(Panel) }

    fn list(v: &Value, depth: u8) -> Option<&[Value]> {
        if depth > 6 { return None; }
        let dict = v.as_dictionary()?;
        if let Some(entries) = dict.get("displays").and_then(Value::as_array) {
            return Some(entries);
        }
        dict.iter().find_map(|(_, sub)| list(sub, depth + 1))
    }

    fn string<'a>(d: &'a Dictionary, keys: &[&str]) -> Option<&'a str> {
        keys.iter().find_map(|k| d.get(*k)?.as_string()).filter(|s| !s.is_empty())
    }

    fn flag(value: Option<&Value>) -> Option<bool> {
        let v = value?;
        if let Some(b) = v.as_boolean() { return Some(b); }
        if let Some(n) = v.as_signed_integer() { return Some(n > 0); }
        match v.as_string()?.to_ascii_lowercase().as_str() {
            "activeon" | "on" | "active" | "true" | "1" => Some(true),
            "off" | "inactive" | "activeoff" | "false" | "0" | "inactiveoff" => Some(false),
            _ => None,
        }
    }

    fn choose(output: &Value) -> Reading {
        let Some(rows) = list(output, 0) else { return Reading::Unknown };
        if rows.is_empty() { return Reading::Unknown; }
        let mut result = Reading::Dark;
        let mut best = 0;
        let mut ambiguous = false;
        for row in rows {
            let Some(d) = row.as_dictionary() else { continue };
            let field = |a: &str, b: &str| flag(d.get(a).or_else(|| d.get(b)));
            let primary = field("primary", "isPrimary") == Some(true);
            let built_in = field("builtIn", "isBuiltIn");
            let name = string(d, &["name", "displayName", "productName"]).unwrap_or("");
            let uid = string(d, &["uniqueId", "uniqueID", "displayUniqueId", "displayUniqueID"]);
            let lcd = |s: &str| matches!(s, "LCD" | "LCD-0" | "LCD-1");
            let internal = lcd(name) || uid.is_some_and(lcd) || built_in == Some(true);
            if built_in == Some(false) || field("external","isExternal") == Some(true)
                || (rows.len() > 1 && !internal && !primary) { continue; }
            let lit = flag(d.get("backlightState"));
            let active = field("active", "isActive");
            if lit == Some(false) || active == Some(false) { continue; }
            if rows.len() > 1 && lit != Some(true) && active != Some(true) { continue; }
            let Some(uid) = uid else {
                if rows.len() == 1 { return Reading::Unknown; }
                continue;
            };
            let score = 1 + 2 * u8::from(lit == Some(true)) + u8::from(active == Some(true));
            if score == best { ambiguous = true; }
            if score <= best { continue; }
            best = score;
            ambiguous = false;
            let rotation = d.get("currentOrientation").or_else(|| d.get("orientation"));
            let left = rotation.is_some_and(|v| {
                matches!(v.as_signed_integer(), Some(3 | 270)) ||
                v.as_string().is_some_and(|s| matches!(s.to_ascii_lowercase().as_str(),
                    "rot270" | "270" | "landscapeleft" | "landscape_left" | "left"))
            });
            let id=d.get("displayId").or_else(||d.get("displayID")).and_then(|v|
                v.as_signed_integer().or_else(||v.as_string()?.parse::<i64>().ok()))
                .unwrap_or(if name=="LCD-1" {2} else {1});
            result = Reading::Lit(Panel { uid:uid.to_owned(), name:name.to_owned(), id, left, dual: rows.len() > 1 });
        }
        if ambiguous { Reading::Dark } else { result }
    }

    async fn read(provider: &mut impl RsdProvider, h: &RsdHandshake) -> Reading {
        let svc = h.services.values().find(|s| s.features.as_ref()
            .is_some_and(|fs| fs.iter().any(|f| f == FEATURE)))
            .or_else(|| h.services.get("com.apple.coredevice.deviceinfo"))
            .or_else(|| h.services.get("com.apple.coredevice.dtdeviceinfod"));
        let Some(svc) = svc else { return Reading::Unknown };
        let query = async {
            let stream = provider.connect_to_service_port(svc.port).await.ok()?;
            let mut client = CoreDeviceServiceClient::new(stream).await.ok()?;
            let v = match client.invoke_with_plist_action(FEATURE, Dictionary::new(), ACTION).await {
                Ok(v) => v,
                Err(_) => client.invoke_with_plist(FEATURE, Dictionary::new()).await.ok()?,
            };
            Some(choose(&v))
        };
        timeout(Duration::from_millis(1800), query).await.ok().flatten().unwrap_or(Reading::Unknown)
    }

    pub(super) struct Selector {
        pub(super) panel: Option<Panel>,
        next: Instant,
    }
    impl Selector {
        pub(super) fn new() -> Self { Self { panel: None, next: Instant::now() } }
        pub(super) fn uid(&self) -> Option<&str> { self.panel.as_ref().map(|p| p.uid.as_str()) }
        pub(super) async fn refresh(&mut self, provider: &mut impl RsdProvider,
                                    h: &RsdHandshake, force: bool) -> Result<(), PublicFailure> {
            if !force && Instant::now() < self.next { return Ok(()); }
            let reading = read(provider, h).await;
            match reading {
                Reading::Lit(p) => self.panel = Some(p),
                Reading::Unknown if self.panel.is_none() => (),
                Reading::Unknown | Reading::Dark => {
                    // A lit panel may briefly disappear during a fold. Never switch to
                    // an unverified default after a panel has already been identified.
                    tokio::time::sleep(Duration::from_millis(140)).await;
                    if let Reading::Lit(p) = read(provider, h).await {
                        self.panel = Some(p);
                    } else {
                        return Err(PublicFailure::new("screenshot_capture_failed","screenshot",true,
                            "No unambiguous lit display is available. Reconnect after unfolding."));
                    }
                }
            }
            let ms = match &self.panel { Some(p) if p.dual => 1100, Some(_) => 2000, None => 4000 };
            self.next = Instant::now() + Duration::from_millis(ms);
            Ok(())
        }

        pub(super) fn geometry(&self, size: PngDimensions) -> DhDisplayGeometry {
            // The Swift decoder converts oriented PNG dimensions to native HID
            // dimensions once. Do not pre-swap here. Duo's wide screen can
            // report rot0 (physical phone upright), despite a landscape image.
            let orientation = if size.width <= size.height { DhOrientation::Portrait }
                else if self.panel.as_ref().is_some_and(|p| p.left) { DhOrientation::LandscapeLeft }
                else { DhOrientation::LandscapeRight };
            DhDisplayGeometry {
                pixel_width: size.width, pixel_height: size.height,
                orientation: orientation as u32, non_flat_orientation: orientation as u32,
                orientation_locked: 0, reserved: [0; 7],
            }
        }
    }

    #[cfg(test)]
    mod tests {
        use super::*;
        fn select(s: &str) -> Reading { choose(&serde_json::from_str::<Value>(s).unwrap()) }
        #[test]
        fn inner_beats_dark_primary_and_external() {
            let input = r#"{"displayInfo":{"displays":[
                {"name":"LCD","uniqueId":"outer","primary":true,"active":true,"backlightState":"off"},
                {"name":"AirPlay","uniqueId":"mirror","active":true,"backlightState":"activeOn"},
                {"name":"LCD-1","uniqueId":"inner","active":true,"backlightState":"activeOn","currentOrientation":"rot90"}
            ]}}"#;
            let Reading::Lit(p) = select(input) else { panic!("expected lit inner display") };
            assert_eq!(p.uid, "inner"); assert_eq!(p.id,2);
            let selector = Selector {panel:Some(p), next: Instant::now()};
            let g = selector.geometry(PngDimensions {width:2853,height:2007});
            assert_eq!((g.pixel_width,g.pixel_height,g.orientation),(2853,2007,DhOrientation::LandscapeRight as u32));
        }
        #[test]
        fn folded_and_legacy() {
            let Reading::Lit(p) = select(r#"{"displays":[{"name":"LCD-1","uniqueID":"inner","active":false},
                {"name":"LCD","displayUniqueId":"outer","isActive":true,"backlightState":1}]}"#)
                else { panic!("expected outer display") };
            assert_eq!(p.uid,"outer");
            assert_eq!(select("{}"),Reading::Unknown);
            assert_eq!(Selector::new().geometry(PngDimensions {width:1398,height:2034}).orientation,DhOrientation::Portrait as u32);
        }
        #[test]
        fn dark_and_ambiguous_are_not_guessed() {
            assert_eq!(select(r#"{"displays":[{"uniqueId":"LCD","backlightState":"activeOff"}]}"#),Reading::Dark);
            assert_eq!(select(r#"{"displays":[{"uniqueId":"LCD","active":true},{"uniqueId":"LCD-1","active":true}]}"#),Reading::Dark);
            assert_eq!(select(r#"{"displays":[{"uniqueId":"mirror","isExternal":true,"active":true}]}"#),Reading::Dark);
        }
        #[test]
        fn left_rotation() {
            let Reading::Lit(p) = select(r#"{"displays":[{"name":"LCD-1","displayUniqueID":"second","orientation":"rot270","active":true}]}"#) else { panic!() };
            let selector = Selector {panel:Some(p), next:Instant::now()};
            assert_eq!(selector.geometry(PngDimensions {width:2853,height:2007}).orientation,DhOrientation::LandscapeLeft as u32);
        }
    }
}
