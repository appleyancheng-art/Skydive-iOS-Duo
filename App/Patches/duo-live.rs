// Skydive iPhone Duo, build 79. Still screenshots and paired input only.
// Never acquire a display-sharing session while preparing or sending a touch.
mod duo_live {
    use super::*;
    use idevice::core_device::HidSurface;
    use tokio::time::timeout;
    use crate::png::PngDimensions;

    // Accept a bounded baseline/progressive JPEG with the dimensions from SOF.
    // ImageIO checks the decoded dimensions again at the Swift boundary.
    pub(super) fn jpeg(data: &[u8]) -> Option<PngDimensions> {
        if !(33..=64*1024*1024).contains(&data.len()) ||
            !data.starts_with(&[255,216,255]) || !data.ends_with(&[255,217]) { return None; }
        let word = |n| Some(u16::from_be_bytes([*data.get(n)?,*data.get(n+1)?]) as usize);
        let mut p=2usize;
        let mut found=None;
        for _ in 0..512 {
            if data.get(p) != Some(&255) {return None;}
            while data.get(p)==Some(&255) {p+=1;}
            let code=*data.get(p)?;
            p+=1;
            let len=word(p)?;
            if len < 2 || p+len > data.len()-2 {return None;}
            match code {
                0xc0..=0xc2 => {
                    if len<11 || found.is_some() || data[p+2]!=8 {return None;}
                    let (h,w)=(word(p+3)?,word(p+5)?);
                    let count=usize::from(data[p+7]);
                    if !(1..=4).contains(&count) || len!=8+count*3 ||
                        !(1..=16384).contains(&w) || !(1..=16384).contains(&h) || w*h>128*1024*1024 {return None;}
                    found=Some(PngDimensions{width:w as u32,height:h as u32});
                }
                0xda if len>=8 && p+len<data.len()-2 => return found,
                0x00 | 0xd0..=0xda => return None,
                _ => (),
            }
            p+=len;
        }
        None
    }

    pub(super) fn same_binding(before:Option<&active_panel::Panel>,now:Option<&active_panel::Panel>)->bool {
        match (before,now) {
            (Some(a),Some(b)) => a.uid == b.uid && (!b.dual || a.dual),
            (None,Some(b)) => !b.dual,
            (None,None) => true,
            (Some(_),None) => false,
        }
    }

    fn surface(target:&active_panel::Panel, items:&[HidSurface]) -> Option<u64> {
        // 1281 is the gesture surface, not a main touchscreen.
        let mut candidates: Vec<_>=items.iter().filter(|s|
            s.service_id>0 && s.service_id!=1281 && s.primary_usage_page==Some(0x0d) &&
            s.primary_usage.is_none_or(|v| v==4 || v==0)).collect();
        if candidates.is_empty() {
            candidates=items.iter().filter(|s|s.service_id>0 && s.service_id!=1281 &&
                s.product.as_deref().is_some_and(|p|p.to_lowercase().contains("touchscreen"))).collect();
        }
        let one = |hits:Vec<u64>| if hits.len()==1 {Some(hits[0])} else {None};
        let exact:Vec<_>=candidates.iter().filter(|c| c.product.as_deref().is_some_and(|n|
            n.split(['(',')',' ',':','[',']',',']).any(|part|part==target.uid))).map(|c|c.service_id).collect();
        if !exact.is_empty() {return one(exact);}
        let names:Vec<_>=candidates.iter().filter(|c| c.product.as_deref().is_some_and(|n|
            n.split(['(',')',' ',':','[',']',',']).any(|part|part==target.name && !part.is_empty()))).map(|c|c.service_id).collect();
        if !names.is_empty() {return one(names);}
        // Use only registered surfaces. Never route a known mismatched panel by guesswork.
        if candidates.iter().any(|c|c.product.as_deref().is_some_and(|n|n.contains("LCD"))) {return None;}
        if candidates.len()==1 {return Some(candidates[0].service_id);}
        if candidates.len()==2 && candidates.iter().all(|c| matches!(c.service_id,257|258)) {
            return Some(if target.name=="LCD-1" {258} else {257});
        }
        None
    }

    fn unavailable() -> PublicFailure {
        PublicFailure::new("display_input_unavailable","touch_input",true,
            "Cannot confirm the touchscreen for the current paired display.")
    }

    // Enumerate the digitizers exposed on our existing, paired HID connection.
    // If the OS does not offer a matching surface, never start a media session.
    pub(super) async fn select_touchscreen(
        target: &active_panel::Panel,
        hid: &mut UniversalHidServiceClient<Box<dyn idevice::ReadWrite>>,
    ) -> Result<(), PublicFailure> {
        let items = timeout(Duration::from_millis(850), hid.list_connected_services())
            .await.map_err(|_| unavailable())?.map_err(|_| unavailable())?;
        let id = surface(target, &items).ok_or_else(unavailable)?;
        hid.select_registered_touchscreen(id);
        Ok(())
    }

    #[cfg(test)]
    mod tests {
        use super::*;
        fn mock(id:u64,name:&str)->HidSurface {
            HidSurface{service_id:id,product:Some(name.into()),primary_usage:Some(4),primary_usage_page:Some(13)}
        }
        #[test] fn surface_binding() {
            let inner=active_panel::Panel{uid:"inner-xyz".into(),name:"LCD-1".into(),id:2,dual:true,left:false};
            let outer=active_panel::Panel{uid:"outer-xyz".into(),name:"LCD".into(),id:1,dual:true,left:false};
            let a=[mock(257,"touchscreen(inner-xyz)"),mock(258,"touchscreen(outer-xyz)")];
            assert_eq!(surface(&inner,&a),Some(257));
            assert_eq!(surface(&outer,&a),Some(258));
            let b=[mock(257,"touchscreen(LCD)"),mock(258,"touchscreen(LCD-1)")];
            assert_eq!(surface(&inner,&b),Some(258));
            assert_eq!(surface(&outer,&b),Some(257));
            assert_eq!(surface(&inner,&b[..1]),None);
            assert_eq!(surface(&inner,&[]),None);
            assert!(same_binding(Some(&inner),Some(&inner)));
            assert!(!same_binding(Some(&inner),Some(&outer)));
            assert!(!same_binding(None,Some(&outer)));
            let gesture=mock(1281,"CoreDevice touchscreen gesture");
            assert_eq!(surface(&outer,&[mock(257,"CoreDevice touchscreen(nil)"),gesture.clone()]),Some(257));
            assert_eq!(surface(&outer,&[gesture]),None);
            assert_eq!(surface(&inner,&[mock(35,"unknown"),mock(36,"unknown")]),None);
        }
        #[test] fn bounded_jpeg_geometry(){
            let mut fake=vec![255,216,255,224,0,3,0,255,192,0,11,8,7,215,11,37,1,1,17,0,
                255,218,0,8,1,1,0,0,63,0,1,2,3,255,217];
            let p=jpeg(&fake).unwrap();assert_eq!((p.width,p.height),(2853,2007));
            for n in 0..fake.len() {assert!(jpeg(&fake[..n]).is_none());}
            fake[12]=255;assert!(jpeg(&fake).is_none());
            fake[12]=7;fake[9]=255;assert!(jpeg(&fake).is_none());
        }
    }
}
