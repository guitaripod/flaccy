//! One polite reader for every source: one request at a time to a host, never
//! sooner than the host's own pause, and as long a wait as a refusal asks for.

use std::collections::HashMap;
use std::io::Read;
use std::time::{Duration, Instant};

use serde_json::Value;

/// How long a host gets between two requests.
const PAUSES: &[(&str, u64)] = &[
    ("itunes.apple.com", 3_100),
    ("en.wikipedia.org", 1_100),
    ("www.wikidata.org", 700),
    ("query.wikidata.org", 2_000),
    ("labs.api.listenbrainz.org", 1_000),
    ("rss.marketingtools.apple.com", 400),
    ("is1-ssl.mzstatic.com", 60),
];
const ATTEMPTS: usize = 7;
const LONGEST_WAIT: u64 = 180;

pub struct Http {
    agent: ureq::Agent,
    name: String,
    last: HashMap<String, Instant>,
    pub requests: usize,
    pub waited: Duration,
}

impl Http {
    /// The name every source sees comes from `DISCOVER_USER_AGENT`, so whoever
    /// runs the job decides what to be known as.
    pub fn new() -> Self {
        Self {
            agent: ureq::AgentBuilder::new().timeout(Duration::from_secs(70)).build(),
            name: std::env::var("DISCOVER_USER_AGENT").unwrap_or_else(|_| "discover-catalogue/1.0".into()),
            last: HashMap::new(),
            requests: 0,
            waited: Duration::ZERO,
        }
    }

    pub fn json(&mut self, url: &str) -> Result<Value, String> {
        parsed(&self.bytes(url, None, "application/json")?)
    }

    pub fn post_form(&mut self, url: &str, fields: &[(&str, &str)]) -> Result<Value, String> {
        parsed(&self.bytes(url, Some(Body::Form(fields)), "application/json")?)
    }

    pub fn post_json(&mut self, url: &str, body: &Value) -> Result<Value, String> {
        parsed(&self.bytes(url, Some(Body::Json(body)), "application/json")?)
    }

    pub fn post_form_text(&mut self, url: &str, fields: &[(&str, &str)], accept: &str) -> Result<String, String> {
        String::from_utf8(self.bytes(url, Some(Body::Form(fields)), accept)?).map_err(|e| e.to_string())
    }

    pub fn get(&mut self, url: &str) -> Result<Vec<u8>, String> {
        self.bytes(url, None, "*/*")
    }

    /// A file too large to hold, read as it comes: however long it takes, as
    /// long as it keeps coming.
    pub fn open(&mut self, url: &str) -> Result<Box<dyn Read + Send + Sync>, String> {
        let agent = ureq::AgentBuilder::new().timeout_connect(Duration::from_secs(30)).timeout_read(Duration::from_secs(60)).build();
        self.requests += 1;
        match agent.get(url).set("User-Agent", &self.name).call() {
            Ok(response) => Ok(response.into_reader()),
            Err(ureq::Error::Status(status, _)) => Err(format!("{} answered {status}", host(url))),
            Err(error) => Err(error.to_string()),
        }
    }

    /// Asks until there is an answer. A refusal or a failing server is asked
    /// again after the wait it names, or a longer one each time; anything else
    /// that is not an answer fails at once.
    fn bytes(&mut self, url: &str, body: Option<Body>, accept: &str) -> Result<Vec<u8>, String> {
        let mut trouble = String::new();
        for attempt in 0..ATTEMPTS {
            self.pause(url);
            self.requests += 1;
            let request = match body {
                Some(_) => self.agent.post(url),
                None => self.agent.get(url),
            }
            .set("User-Agent", &self.name)
            .set("Accept", accept);
            let answer = match &body {
                Some(Body::Form(fields)) => request.send_form(fields),
                Some(Body::Json(value)) => request.send_json(value),
                None => request.call(),
            };
            let wait = match answer {
                Ok(response) => {
                    let mut bytes = Vec::new();
                    match response.into_reader().take(400_000_000).read_to_end(&mut bytes) {
                        Ok(_) => return Ok(bytes),
                        Err(error) => {
                            trouble = error.to_string();
                            5
                        }
                    }
                }
                Err(ureq::Error::Status(status @ (429 | 500 | 502 | 503 | 504 | 403), response)) => {
                    trouble = format!("answered {status}");
                    if status == 403 && !url.contains("itunes.apple.com") {
                        return Err(format!("{} {trouble}", host(url)));
                    }
                    let asked = response.header("Retry-After").and_then(|value| value.parse().ok());
                    asked.unwrap_or(10u64 << attempt.min(4))
                }
                Err(ureq::Error::Status(status, _)) => return Err(format!("{} answered {status}", host(url))),
                Err(error) => {
                    trouble = error.to_string();
                    5 << attempt.min(4)
                }
            };
            let wait = Duration::from_secs(wait.clamp(1, LONGEST_WAIT));
            self.waited += wait;
            std::thread::sleep(wait);
        }
        Err(format!("{} gave no answer: {trouble}", host(url)))
    }

    fn pause(&mut self, url: &str) {
        let host = host(url);
        let gap = PAUSES.iter().find(|(known, _)| *known == host).map_or(500, |(_, gap)| *gap);
        if let Some(last) = self.last.get(host) {
            let ready = *last + Duration::from_millis(gap);
            if let Some(left) = ready.checked_duration_since(Instant::now()) {
                std::thread::sleep(left);
            }
        }
        self.last.insert(host.to_string(), Instant::now());
    }
}

enum Body<'a> {
    Form(&'a [(&'a str, &'a str)]),
    Json(&'a Value),
}

fn parsed(bytes: &[u8]) -> Result<Value, String> {
    serde_json::from_slice(bytes).map_err(|error| format!("unreadable answer: {error}"))
}

fn host(url: &str) -> &str {
    url.split("://").nth(1).unwrap_or(url).split('/').next().unwrap_or(url)
}
