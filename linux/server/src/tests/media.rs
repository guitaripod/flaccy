//! Streaming, downloads, conversion and cover pictures.

use axum::http::StatusCode;

use super::TestServer;

fn stream_uri(id: &str) -> String {
    format!("/rest/stream?{}&id={id}", TestServer::login())
}

async fn first_song(server: &TestServer) -> (String, Vec<u8>) {
    let id = server.song_id("Opening").await;
    let bytes = std::fs::read(server.music().join("Drill Band/Rough Cuts/01 Opening.wav")).unwrap();
    (id, bytes)
}

#[tokio::test]
async fn stream_sends_the_original_file_with_range_headers() {
    let server = TestServer::new().await;
    server.standard_library();
    let (id, original) = first_song(&server).await;
    let full = server.get(&stream_uri(&id)).await;
    assert_eq!(full.status, StatusCode::OK);
    assert_eq!(full.body, original);
    assert_eq!(full.header("accept-ranges"), "bytes");
    assert!(!full.header("last-modified").is_empty());
    assert_eq!(full.header("content-length"), original.len().to_string());

    let head = server
        .send(
            axum::http::Request::builder()
                .method("HEAD")
                .uri(stream_uri(&id))
                .body(axum::body::Body::empty())
                .unwrap(),
        )
        .await;
    assert_eq!(head.status, StatusCode::OK);
    assert!(head.body.is_empty());
    assert_eq!(head.header("content-length"), original.len().to_string());
}

#[tokio::test]
async fn a_range_request_answers_206_with_content_range() {
    let server = TestServer::new().await;
    server.standard_library();
    let (id, original) = first_song(&server).await;
    let partial = server.get_with(&stream_uri(&id), &[("range", "bytes=10-109")]).await;
    assert_eq!(partial.status, StatusCode::PARTIAL_CONTENT);
    assert_eq!(partial.header("content-range"), format!("bytes 10-109/{}", original.len()));
    assert_eq!(partial.body, original[10..110].to_vec());

    let tail = server.get_with(&stream_uri(&id), &[("range", "bytes=-50")]).await;
    assert_eq!(tail.status, StatusCode::PARTIAL_CONTENT);
    assert_eq!(tail.body, original[original.len() - 50..].to_vec());

    let beyond = server
        .get_with(&stream_uri(&id), &[("range", &format!("bytes={}-", original.len() + 5))])
        .await;
    assert_eq!(beyond.status, StatusCode::RANGE_NOT_SATISFIABLE);
}

#[tokio::test]
async fn if_range_with_a_stale_date_returns_the_whole_file() {
    let server = TestServer::new().await;
    server.standard_library();
    let (id, original) = first_song(&server).await;
    let last_modified = server.get(&stream_uri(&id)).await.header("last-modified").to_string();

    let fresh = server
        .get_with(&stream_uri(&id), &[("range", "bytes=0-9"), ("if-range", &last_modified)])
        .await;
    assert_eq!(fresh.status, StatusCode::PARTIAL_CONTENT);
    assert_eq!(fresh.body.len(), 10);

    let stale = server
        .get_with(
            &stream_uri(&id),
            &[("range", "bytes=0-9"), ("if-range", "Thu, 01 Jan 1970 00:00:00 GMT")],
        )
        .await;
    assert_eq!(stale.status, StatusCode::OK);
    assert_eq!(stale.body, original);
    assert!(stale.headers.get("content-range").is_none());
}

#[tokio::test]
async fn a_file_removed_after_the_scan_is_reported_not_crashed_on() {
    let server = TestServer::new().await;
    server.standard_library();
    let (id, _) = first_song(&server).await;
    std::fs::remove_file(server.music().join("Drill Band/Rough Cuts/01 Opening.wav")).unwrap();
    let reply = server.get(&format!("{}&f=json", stream_uri(&id))).await;
    assert_eq!(reply.status, StatusCode::OK);
    assert!(reply.text().contains("\"code\":70"), "{}", reply.text());
    let unknown = server.get(&format!("{}&f=json", stream_uri("s999999"))).await;
    assert!(unknown.text().contains("\"code\":70"));
}

#[tokio::test]
async fn download_is_the_raw_file_as_an_attachment() {
    let server = TestServer::new().await;
    server.standard_library();
    let (id, original) = first_song(&server).await;
    let reply = server
        .get(&format!("/rest/download?{}&id={id}", TestServer::login()))
        .await;
    assert_eq!(reply.status, StatusCode::OK);
    assert_eq!(reply.body, original);
    assert!(reply.header("content-disposition").starts_with("attachment; filename=\"01 Opening.wav\""));
}

#[tokio::test]
async fn raw_format_and_a_zero_bit_rate_stay_untouched() {
    let server = TestServer::with_ffmpeg("/nonexistent/ffmpeg").await;
    server.standard_library();
    let (id, original) = first_song(&server).await;
    for extra in ["format=raw", "maxBitRate=0", "format=raw&maxBitRate=0&estimateContentLength=true"] {
        let reply = server.get(&format!("{}&{extra}", stream_uri(&id))).await;
        assert_eq!(reply.body, original, "{extra}");
    }
}

#[tokio::test]
async fn a_missing_ffmpeg_answers_error_0_saying_to_install_it() {
    let server = TestServer::with_ffmpeg("/nonexistent/ffmpeg").await;
    server.standard_library();
    let (id, _) = first_song(&server).await;
    let reply = server.get(&format!("{}&f=json&format=mp3", stream_uri(&id))).await;
    let answer: serde_json::Value = serde_json::from_slice(&reply.body).unwrap();
    assert_eq!(answer["subsonic-response"]["error"]["code"], 0);
    let message = answer["subsonic-response"]["error"]["message"].as_str().unwrap();
    assert!(message.contains("ffmpeg") && message.contains("install"), "{message}");

    let bad_format = server.get(&format!("{}&f=json&format=wma", stream_uri(&id))).await;
    assert!(bad_format.text().contains("use raw, mp3, opus, aac or mp4"));
}

#[tokio::test]
async fn a_server_without_ffmpeg_refuses_a_format_but_sends_the_original_for_a_bit_rate() {
    let server = TestServer::without_ffmpeg().await;
    server.standard_library();
    let (id, original) = first_song(&server).await;
    let reply = server.get(&format!("{}&f=json&format=mp3", stream_uri(&id))).await;
    let answer: serde_json::Value = serde_json::from_slice(&reply.body).unwrap();
    assert_eq!(answer["subsonic-response"]["error"]["code"], 0);
    assert_eq!(
        answer["subsonic-response"]["error"]["message"],
        "Converting audio needs ffmpeg, which this server does not have; ask for the original file."
    );
    let limited = server.get(&format!("{}&maxBitRate=64", stream_uri(&id))).await;
    assert_eq!(limited.status, StatusCode::OK);
    assert_eq!(limited.body, original);
}

fn ffmpeg_present() -> bool {
    std::process::Command::new("ffmpeg")
        .arg("-version")
        .output()
        .is_ok_and(|output| output.status.success())
}

#[tokio::test]
async fn ffmpeg_converts_to_the_format_asked_for() {
    if !ffmpeg_present() {
        return;
    }
    let server = TestServer::new().await;
    server.standard_library();
    let (id, original) = first_song(&server).await;

    let mp3 = server.get(&format!("{}&format=mp3&maxBitRate=96", stream_uri(&id))).await;
    assert_eq!(mp3.status, StatusCode::OK);
    assert_eq!(mp3.header("content-type"), "audio/mpeg");
    assert!(mp3.headers.get("content-length").is_none());
    assert!(!mp3.body.is_empty());
    assert!(mp3.body.starts_with(b"ID3") || mp3.body[0] == 0xFF, "not an mp3 stream");
    assert_ne!(mp3.body, original);

    let opus = server.get(&format!("{}&format=opus", stream_uri(&id))).await;
    assert_eq!(opus.header("content-type"), "audio/ogg");
    assert!(opus.body.starts_with(b"OggS"));

    let aac = server.get(&format!("{}&format=aac", stream_uri(&id))).await;
    assert_eq!(aac.header("content-type"), "audio/aac");
    assert!(aac.body.len() > 100 && aac.body[0] == 0xFF);

    let limited = server.get(&format!("{}&maxBitRate=64", stream_uri(&id))).await;
    assert_eq!(limited.header("content-type"), "audio/mpeg");

    let mp4 = server.get(&format!("{}&format=mp4&maxBitRate=256", stream_uri(&id))).await;
    assert_eq!(mp4.status, StatusCode::OK);
    assert_eq!(mp4.header("content-type"), "audio/mp4");
    assert_eq!(mp4.header("content-length"), mp4.body.len().to_string());
    assert_eq!(&mp4.body[4..8], b"ftyp", "not an mp4 file");
    let moov = mp4.body.windows(4).position(|window| window == b"moov");
    let mdat = mp4.body.windows(4).position(|window| window == b"mdat");
    assert!(moov.is_some() && moov < mdat, "the mp4 is not one whole file with its index first");
    assert!(mp4.body.windows(4).any(|window| window == b"elst"), "the mp4 lost the edit list that trims the priming");
}

fn png(width: u32, height: u32) -> Vec<u8> {
    let image = image::RgbImage::from_pixel(width, height, image::Rgb([20, 120, 220]));
    let mut bytes = Vec::new();
    image::DynamicImage::ImageRgb8(image)
        .write_to(&mut std::io::Cursor::new(&mut bytes), image::ImageFormat::Png)
        .unwrap();
    bytes
}

#[tokio::test]
async fn cover_art_serves_the_stored_cover_and_resizes_it_into_the_cache() {
    let server = TestServer::new().await;
    server.standard_library();
    let album = server.album_id("Rough Cuts").await;
    let uri = format!("/rest/getCoverArt?{}&id={album}", TestServer::login());

    let none = server.get(&format!("{uri}&f=json")).await;
    assert!(none.text().contains("\"code\":70"), "{}", none.text());

    let cover = png(300, 150);
    server
        .state
        .db()
        .set_custom_cover(&[("Rough Cuts".to_string(), "Drill Band".to_string())], &cover)
        .unwrap();

    let original = server.get(&uri).await;
    assert_eq!(original.header("content-type"), "image/png");
    assert_eq!(original.body, cover);

    let small = server.get(&format!("{uri}&size=60")).await;
    assert_eq!(small.header("content-type"), "image/jpeg");
    let decoded = image::load_from_memory(&small.body).unwrap();
    assert_eq!((decoded.width(), decoded.height()), (64, 32));
    let cached = std::fs::read_dir(server.state.0.config.covers_dir()).unwrap().count();
    assert_eq!(cached, 1);

    let by_song = server.song_id("Opening").await;
    let song_cover = server
        .get(&format!("/rest/getCoverArt?{}&id={by_song}", TestServer::login()))
        .await;
    assert_eq!(song_cover.body, cover);

    let artist = server.json("getArtists", "").await;
    let first_artist = artist.envelope.artists.unwrap().index.unwrap()[0].artist.as_ref().unwrap()[0]
        .id
        .clone()
        .unwrap();
    let by_artist = server
        .get(&format!("/rest/getCoverArt?{}&id={first_artist}", TestServer::login()))
        .await;
    assert_eq!(by_artist.body, cover);
}

#[tokio::test]
async fn a_picture_put_beside_the_songs_is_served_after_the_next_scan_and_moves_the_last_one() {
    let server = TestServer::new().await;
    server.standard_library();
    let album = server.album_id("Second Light").await;
    let uri = format!("/rest/getCoverArt?{}&id={album}", TestServer::login());
    assert!(server.get(&format!("{uri}&f=json")).await.text().contains("cover.jpg beside the songs"));
    assert!(!server.scan().changed_songs());

    let cover = png(40, 40);
    std::fs::write(server.music().join("The Echo/Second Light/folder.png"), &cover).unwrap();
    let summary = server.scan();

    assert_eq!((summary.added, summary.covers, summary.changed_songs()), (0, 1, true));
    assert!(summary.describe(6).contains("0 new versions, 1 cover found beside its songs, 6 songs"), "{}", summary.describe(6));
    assert_eq!(server.get(&uri).await.body, cover);
    assert!(!server.scan().changed_songs());
}

#[tokio::test]
async fn a_resized_cover_nobody_asks_for_goes_and_one_in_use_stays() {
    let server = TestServer::new().await;
    let covers = server.state.0.config.covers_dir();
    std::fs::create_dir_all(&covers).unwrap();
    let days_ago = |days: u64| std::time::SystemTime::now() - std::time::Duration::from_secs(days * 24 * 60 * 60);
    for (name, days) in [("al-old-64-a.jpg", 91), ("al-used-64-b.jpg", 89)] {
        std::fs::write(covers.join(name), b"cover").unwrap();
        std::fs::File::options().append(true).open(covers.join(name)).unwrap().set_modified(days_ago(days)).unwrap();
    }
    crate::maintenance::tidy_once(&server.state).await;
    let left: Vec<_> = std::fs::read_dir(&covers).unwrap().flatten().map(|entry| entry.file_name()).collect();
    assert_eq!(left, ["al-used-64-b.jpg"]);
}

#[tokio::test]
async fn every_requested_size_lands_in_one_of_five_cache_files() {
    let server = TestServer::new().await;
    server.standard_library();
    let album = server.album_id("Rough Cuts").await;
    server
        .state
        .db()
        .set_custom_cover(&[("Rough Cuts".to_string(), "Drill Band".to_string())], &png(1500, 800))
        .unwrap();
    let uri = format!("/rest/getCoverArt?{}&id={album}", TestServer::login());
    for size in 33..=300 {
        server.get(&format!("{uri}&size={size}")).await;
    }
    let widest = server.get(&format!("{uri}&size=100000")).await;
    let decoded = image::load_from_memory(&widest.body).unwrap();
    assert_eq!(decoded.width(), 1024);
    let cached = std::fs::read_dir(server.state.0.config.covers_dir()).unwrap().count();
    assert!(cached <= 5, "{cached} cached files for 268 different sizes");
}
