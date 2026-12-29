
// Skydive: put back everything a snapshot holds, not only its text. Entries the
// phone could not hand over are left out rather than replaced with empty data.
impl<R: ReadWrite> PasteboardServiceClient<R> {
    pub async fn restore(
        &mut self,
        snapshot: &PasteboardSnapshot,
        pasteboard_name: &str,
    ) -> Result<(), IdeviceError> {
        let mut items = Vec::new();
        for item in &snapshot.items {
            let mut data = Dictionary::new();
            for entry in &item.data {
                if let PasteboardPayload::Inline(bytes) = &entry.payload {
                    data.insert(entry.uti.clone(), xpc!({ "data": bytes.as_slice() }));
                }
            }
            // Keep the original order: apps prefer the first type they support.
            let mut types: Vec<String> =
                item.types.iter().filter(|t| data.contains_key(t.as_str())).cloned().collect();
            for entry in &item.data {
                if data.contains_key(&entry.uti) && !types.contains(&entry.uti) {
                    types.push(entry.uti.clone());
                }
            }
            if types.is_empty() { continue; }
            items.push(xpc!({ "types": types, "data": XPCObject::Dictionary(data) }));
        }
        let msg = xpc!({
            "command": "SET",
            "pasteboardName": pasteboard_name,
            "items": XPCObject::Array(items),
            "sourceMetadata": XPCObject::Null,
        });
        self.inner.send_object(msg, true).await?;
        self.inner.recv().await?;
        Ok(())
    }
}
