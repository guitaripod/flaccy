//! Asking to join, end to end: a device asks, a person's device or the command line answers, and the secret becomes a token.

mod common;

use std::time::{Duration, Instant};

use common::http::{Device, Harness, Reply};
use flaccy_server::security::requests::{MAX_PER_SOURCE, MAX_WAITING};
use flaccy_server::security::Role;
use futures_util::StreamExt;
use serde_json::{json, Value};
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::Message;

const REQUESTS: &str = "/flaccy/v1/devices/requests";

struct Asked {
    id: String,
    secret: String,
    code: String,
}

async fn ask(harness: &Harness, name: &str) -> Asked {
    let reply = harness.post_json(REQUESTS, None, &[], &json!({ "name": name, "platform": "tvos" })).await;
    assert_eq!(reply.status, 201, "{}", String::from_utf8_lossy(&reply.body));
    let body = reply.json();
    let text = |key: &str| body[key].as_str().unwrap().to_owned();
    Asked { id: text("request"), secret: text("secret"), code: text("code") }
}

async fn progress(harness: &Harness, asked: &Asked, wait: u64) -> Reply {
    harness.get(&format!("{REQUESTS}/{}?wait={wait}", asked.id), Some(&asked.secret)).await
}

async fn answer(harness: &Harness, device: &Device, asked: &Asked, verb: &str) -> Reply {
    harness.post_json(&format!("{REQUESTS}/{}/{verb}", asked.id), Some(&device.token), &[], &json!({})).await
}

#[tokio::test(flavor = "multi_thread")]
async fn an_allowed_device_is_in_with_the_secret_it_already_holds() {
    let harness = Harness::start().await;
    let phone = harness.enroll("alice", Role::Admin).await;
    let tv = ask(&harness, "Living Room").await;
    assert_eq!((tv.secret.len(), tv.code.len()), (43, 4));
    assert_eq!(progress(&harness, &tv, 0).await.json()["status"], "waiting");
    assert_eq!(harness.get("/flaccy/v1/me", Some(&tv.secret)).await.status, 401, "a question is no key");

    let listed = harness.get(REQUESTS, Some(&phone.token)).await.json();
    assert_eq!(listed["requests"][0]["name"], "Living Room");
    assert_eq!(listed["requests"][0]["platform"], "tvos");
    assert_eq!(listed["requests"][0]["code"], json!(tv.code));

    let waiting = async {
        let started = Instant::now();
        (progress(&harness, &tv, 25).await.json(), started.elapsed())
    };
    let answering = async {
        tokio::time::sleep(Duration::from_millis(200)).await;
        answer(&harness, &phone, &tv, "allow").await
    };
    let ((told, waited), allowed) = tokio::join!(waiting, answering);
    assert_eq!(allowed.status, 200);
    assert_eq!(told["status"], "allowed");
    assert_eq!(told["user"]["name"], "alice");
    assert!(told["incarnation"].is_string());
    assert!(waited < Duration::from_secs(2), "the answer must arrive at once, not after {waited:?}");

    let me = harness.get("/flaccy/v1/hello", Some(&tv.secret)).await.json();
    assert_eq!(me["caller"]["device"], told["device"]);
    assert_eq!(progress(&harness, &tv, 0).await.json()["device"], told["device"], "an answer lost on the way is read again");
    assert_eq!(answer(&harness, &phone, &tv, "deny").await.status, 410, "an answer stands");
    harness.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_denied_device_stays_out() {
    let harness = Harness::start().await;
    let phone = harness.enroll("alice", Role::Member).await;
    let tv = ask(&harness, "Bedroom").await;
    assert_eq!(answer(&harness, &phone, &tv, "deny").await.status, 200);
    assert_eq!(progress(&harness, &tv, 25).await.json()["status"], "denied");
    assert_eq!(harness.get("/flaccy/v1/me", Some(&tv.secret)).await.status, 401);
    harness.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_withdrawn_question_leaves_the_list_and_cannot_be_allowed() {
    let harness = Harness::start().await;
    let phone = harness.enroll("alice", Role::Admin).await;
    let tv = ask(&harness, "Living Room").await;
    let stranger = harness.call("DELETE", &format!("{REQUESTS}/{}", tv.id), Some("someone-else"), &[], &[]).await.json();
    assert_eq!(stranger["withdrawn"], false);
    let own = harness.call("DELETE", &format!("{REQUESTS}/{}", tv.id), Some(&tv.secret), &[], &[]).await.json();
    assert_eq!(own["withdrawn"], true);
    assert_eq!(harness.get(REQUESTS, Some(&phone.token)).await.json()["requests"], json!([]));
    assert_eq!(answer(&harness, &phone, &tv, "allow").await.status, 410);
    harness.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn only_the_asker_reads_an_answer_and_only_a_known_device_gives_one() {
    let harness = Harness::start().await;
    let tv = ask(&harness, "Living Room").await;
    let other = ask(&harness, "Bedroom").await;
    let borrowed = harness.get(&format!("{REQUESTS}/{}", tv.id), Some(&other.secret)).await;
    assert_eq!(borrowed.status, 404);
    assert_eq!(harness.get(&format!("{REQUESTS}/{}", tv.id), None).await.status, 404);
    for path in [REQUESTS.to_owned(), format!("{REQUESTS}/{}/allow", tv.id)] {
        let method = if path == REQUESTS { "GET" } else { "POST" };
        let refused = harness.call(method, &path, Some(&tv.secret), &[("Content-Type", "application/json")], b"{}").await;
        assert_eq!(refused.status, 401, "{path}");
    }
    harness.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn nobody_buries_a_person_under_questions() {
    let harness = Harness::start().await;
    for index in 0..MAX_WAITING.min(MAX_PER_SOURCE) {
        ask(&harness, &format!("TV {index}")).await;
    }
    let refused = harness.post_json(REQUESTS, None, &[], &json!({ "name": "One more", "platform": "tvos" })).await;
    assert_eq!((refused.status, refused.code()), (429, "rate_limited".to_owned()));
    assert!(refused.header("retry-after").unwrap().parse::<u64>().unwrap() >= 1);
    harness.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_live_device_hears_of_a_question_and_of_its_end() {
    let harness = Harness::start().await;
    let phone = harness.enroll("alice", Role::Admin).await;
    let mut request = format!("ws://{}/flaccy/v1/live", harness.address).into_client_request().unwrap();
    request.headers_mut().insert("Authorization", format!("Bearer {}", phone.token).parse().unwrap());
    let (mut socket, _) = tokio_tungstenite::connect_async(request).await.unwrap();
    let mut next_question = async || loop {
        let message = tokio::time::timeout(Duration::from_secs(5), socket.next()).await.expect("a frame in time").unwrap().unwrap();
        let Message::Text(text) = message else { continue };
        let frame: Value = serde_json::from_str(text.as_str()).unwrap();
        if frame["t"] == "requests" {
            return frame["waiting"].clone();
        }
    };
    let tv = ask(&harness, "Living Room").await;
    let waiting = next_question().await;
    assert_eq!((waiting[0]["id"].as_str(), waiting[0]["code"].as_str()), (Some(tv.id.as_str()), Some(tv.code.as_str())));
    answer(&harness, &phone, &tv, "allow").await;
    assert_eq!(next_question().await, json!([]));
    harness.stop().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn the_command_line_answers_by_code_and_the_waiting_device_hears_it() {
    let harness = Harness::start().await;
    harness.user("alice", Role::Admin).await;
    let config = harness.dir.file("config.toml");
    let text = format!(
        "music_folder = '{}'\ndata_dir = '{}'\nport = 4549\nonline_lookups = false\n",
        harness.dir.file("music").display(),
        harness.dir.file("data").display()
    );
    std::fs::write(&config, text).unwrap();
    let run = |args: Vec<String>| {
        let mut command = tokio::process::Command::new(env!("CARGO_BIN_EXE_flaccy-server"));
        command.arg("--config").arg(&config).args(args);
        async move {
            let output = command.output().await.unwrap();
            (output.status.success(), String::from_utf8_lossy(&output.stdout).into_owned())
        }
    };
    let words = |line: &str| line.split(' ').map(str::to_owned).collect::<Vec<_>>();
    let tv = ask(&harness, "Living Room").await;
    let (ok, listed) = run(words("device waiting")).await;
    assert!(ok && listed.contains(&tv.code) && listed.contains("Living Room"), "{listed}");
    let wrong = if tv.code == "0000" { "0001" } else { "0000" };
    assert!(!run(words(&format!("device allow {wrong}"))).await.0);
    let (told, (ok, said)) = tokio::join!(progress(&harness, &tv, 25), run(words(&format!("device allow {}", tv.code))));
    assert!(ok, "{said}");
    assert!(said.contains("Living Room") && said.contains("alice"), "{said}");
    assert_eq!(told.json()["status"], "allowed");
    harness.stop().await;
}
