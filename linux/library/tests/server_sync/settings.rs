use crate::double::Double;
use crate::rig::Device;
use flaccy_library::server_sync::{
    offer_settings, record_scalar, Backoff, Driver, ScalarSink, TokenStore,
};
use flaccy_shared::synced_settings::SOUND_CHECK;
use serde_json::{json, Value};
use std::sync::{Arc, Mutex};

#[derive(Default)]
struct Settings(Mutex<Vec<(String, Option<Value>)>>);

impl Settings {
    fn last(&self, key: &str) -> Option<Option<Value>> {
        self.0
            .lock()
            .unwrap()
            .iter()
            .rev()
            .find(|(seen, _)| seen == key)
            .map(|(_, value)| value.clone())
    }
}

impl ScalarSink for Settings {
    fn apply(&self, key: &str, value: Option<&Value>) {
        self.0
            .lock()
            .unwrap()
            .push((key.to_owned(), value.cloned()));
    }
}

fn listening(label: &str) -> (Device, Arc<Settings>) {
    let mut device = Device::new(label, &[]);
    let settings = Arc::new(Settings::default());
    device.driver = Driver::new(
        TokenStore::new(device.dir.join("sync-token")),
        Some(settings.clone()),
    )
    .with_backoff(Backoff::NONE);
    (device, settings)
}

fn sound_check_on() -> Vec<(String, Value)> {
    vec![(SOUND_CHECK.to_owned(), json!(true))]
}

#[test]
fn sound_check_turned_on_here_turns_it_on_on_the_other_device() {
    let double = Double::start();
    let mut first = Device::new("a", &[]);
    let (mut second, settings) = listening("b");
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    record_scalar(&first.db, SOUND_CHECK, json!(true)).unwrap();
    first.sync();
    second.sync();
    assert_eq!(settings.last(SOUND_CHECK), Some(Some(json!(true))));
    record_scalar(&first.db, SOUND_CHECK, json!(false)).unwrap();
    first.sync();
    second.sync();
    assert_eq!(settings.last(SOUND_CHECK), Some(Some(json!(false))));
}

#[test]
fn an_offered_setting_reaches_a_server_that_has_none_and_is_offered_once_per_link() {
    let double = Double::start();
    let mut first = Device::new("a", &[]);
    let (mut second, settings) = listening("b");
    assert!(!offer_settings(&first.db, &sound_check_on()).unwrap());
    first.connect(&double, "marcus");
    second.connect(&double, "marcus");
    let offered = vec![
        (SOUND_CHECK.to_owned(), json!(true)),
        ("bogus/key".to_owned(), json!(1)),
    ];
    assert!(offer_settings(&first.db, &offered).unwrap());
    assert!(!offer_settings(&first.db, &offered).unwrap());
    first.sync();
    second.sync();
    assert_eq!(settings.last(SOUND_CHECK), Some(Some(json!(true))));
    assert_eq!(settings.last("bogus/key"), None);
}

#[test]
fn an_offered_setting_loses_to_the_one_another_device_already_chose() {
    let double = Double::start();
    let (mut first, mine) = listening("a");
    let (mut second, theirs) = listening("b");
    second.connect(&double, "marcus");
    record_scalar(&second.db, SOUND_CHECK, json!(false)).unwrap();
    second.sync();
    first.connect(&double, "marcus");
    assert!(offer_settings(&first.db, &sound_check_on()).unwrap());
    first.sync();
    first.sync();
    second.sync();
    assert_eq!(mine.last(SOUND_CHECK), Some(Some(json!(false))));
    assert_ne!(theirs.last(SOUND_CHECK), Some(Some(json!(true))));
}
