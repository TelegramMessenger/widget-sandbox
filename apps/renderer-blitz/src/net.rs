//! The renderer's only "network": `data:` URLs decoded in process. Anything
//! else is refused and reported, which is the renderer-side half of invariant 4
//! (the validator already strips every other URL before an op gets here).

use blitz_traits::net::{Bytes, NetHandler, NetProvider, Request};
use std::sync::Mutex;

pub struct DataOnlyNet {
    /// Refused URLs (scheme + first 80 chars), drained into `url-blocked` diagnostics.
    pub blocked: Mutex<Vec<String>>,
}

impl DataOnlyNet {
    pub fn new() -> Self {
        Self { blocked: Mutex::new(Vec::new()) }
    }
}

impl NetProvider for DataOnlyNet {
    fn fetch(&self, _doc_id: usize, request: Request, handler: Box<dyn NetHandler>) {
        let url = request.url.as_str().to_string();
        if request.url.scheme() == "data" {
            if let Ok(data_url) = data_url::DataUrl::process(&url) {
                if let Ok((body, _fragment)) = data_url.decode_to_vec() {
                    handler.bytes(url, Bytes::from(body));
                }
            }
            return;
        }
        let mut blocked = self.blocked.lock().unwrap();
        if blocked.len() < 50 {
            blocked.push(format_blocked_url(&url));
        }
    }
}

fn format_blocked_url(url: &str) -> String {
    let mut chars = url.chars();
    let mut shown: String = chars.by_ref().take(80).collect();
    if chars.next().is_some() {
        shown.push('…');
    }
    shown
}

#[cfg(test)]
mod tests {
    use super::*;
    use blitz_traits::net::Url;
    use std::sync::Arc;

    struct Sink(Arc<Mutex<Option<Vec<u8>>>>);

    impl NetHandler for Sink {
        fn bytes(self: Box<Self>, _resolved_url: String, bytes: Bytes) {
            *self.0.lock().unwrap() = Some(bytes.to_vec());
        }
    }

    #[test]
    fn non_ascii_blocked_urls_only_add_ellipsis_past_80_chars() {
        let under = format!("https://example.com/{}", "я".repeat(35));
        assert!(under.chars().count() < 80);
        assert!(under.len() > 80);
        assert_eq!(format_blocked_url(&under), under);

        let exact = "ж".repeat(80);
        assert_eq!(exact.chars().count(), 80);
        assert_eq!(exact.len(), 160);
        assert_eq!(format_blocked_url(&exact), exact);

        let over = format!("{exact}!");
        assert_eq!(format_blocked_url(&over), format!("{exact}…"));
    }

    #[test]
    fn data_only_net_serves_data_urls_and_truncates_long_refused_urls() {
        let net = DataOnlyNet::new();
        let received = Arc::new(Mutex::new(None));
        net.fetch(
            0,
            Request::get(Url::parse("data:text/plain,hello").unwrap()),
            Box::new(Sink(received.clone())),
        );
        let body = received.lock().unwrap().take().expect("data URL decoded");
        assert_eq!(body, b"hello");
        assert!(net.blocked.lock().unwrap().is_empty());

        let short = "https://example.com/short";
        net.fetch(
            0,
            Request::get(Url::parse(short).unwrap()),
            Box::new(Sink(received.clone())),
        );
        let long_url = format!("https://example.com/{}", "a".repeat(80));
        net.fetch(
            0,
            Request::get(Url::parse(&long_url).unwrap()),
            Box::new(Sink(received)),
        );
        let blocked = net.blocked.lock().unwrap();
        assert_eq!(blocked.len(), 2);
        assert_eq!(blocked[0], short);
        let expected_prefix: String = long_url.chars().take(80).collect();
        assert_eq!(blocked[1], format!("{expected_prefix}…"));
    }
}
