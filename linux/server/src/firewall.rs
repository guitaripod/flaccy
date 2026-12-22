//! The Windows Firewall rule that lets other devices reach the server.
//!
//! Windows asks when a program first listens. A person who closes that question, or who is not an administrator, leaves
//! rules behind that block the program for good, and the phone then never connects. So setup adds the rule before the
//! server first listens, and takes such rules back. It admits the devices the server itself admits: those on this
//! network and those on the tailnet. A person without this rule can still allow the program in Windows Security.

use std::path::Path;

use crate::runner::{RunError, Runner};

const RULE_NAME: &str = "Flaccy Server";
const SOURCES: &str = "localsubnet,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,169.254.0.0/16,100.64.0.0/10,fc00::/7,fe80::/10";
const BLOCKED: &str = "0";

/// What Windows Firewall does with a device that connects to the server on the networks this computer is on now.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Firewall {
    /// It lets the device in, or it is switched off.
    Open,
    /// A rule refuses the device, which wins over any that allows it.
    Blocked,
    /// No rule allows the device.
    NoRule,
    /// Windows did not say.
    Unknown,
}

/// Asks Windows what it does with connections to `executable`.
pub fn state(runner: &dyn Runner, executable: &Path) -> Firewall {
    judged(&ask(runner, executable))
}

/// Whether a rule lets devices reach `executable`, on these networks or on others, the firewall being on or off.
pub fn has_rule(runner: &dyn Runner, executable: &Path) -> bool {
    ask(runner, executable)
        .lines()
        .any(|line| matches!(line.split_whitespace().collect::<Vec<_>>().as_slice(), ["rule", action, _] if *action != BLOCKED))
}

/// What Windows said to [`question`], or nothing.
fn ask(runner: &dyn Runner, executable: &Path) -> String {
    let script = question(executable);
    runner.run("powershell", &["-NoProfile", "-NonInteractive", "-Command", &script]).map(|output| output.stdout).unwrap_or_default()
}

/// Adds the rule, in place of any that Windows holds for `executable`, once the person has allowed it.
pub fn open(runner: &dyn Runner, executable: &Path) -> Result<(), RunError> {
    runner.run_as_administrator("cmd.exe", &format!("/c {} & {}", removal(executable), addition(executable)))
}

/// Takes every rule for `executable` back, once the person has allowed it.
pub fn close(runner: &dyn Runner, executable: &Path) -> Result<(), RunError> {
    runner.run_as_administrator("cmd.exe", &format!("/c {}", removal(executable)))
}

/// What a person types as an administrator to add the rule themselves, line by line.
pub fn by_hand(executable: &Path) -> [String; 2] {
    [removal(executable), addition(executable)]
}

fn removal(executable: &Path) -> String {
    format!("netsh advfirewall firewall delete rule name=all program=\"{}\"", executable.display())
}

fn addition(executable: &Path) -> String {
    format!(
        "netsh advfirewall firewall add rule name=\"{RULE_NAME}\" dir=in action=allow protocol=TCP profile=any remoteip=\"{SOURCES}\" program=\"{}\"",
        executable.display()
    )
}

/// The profiles in force and which of them are guarded, then each rule about this program: `rule <action> <profiles>`.
fn question(executable: &Path) -> String {
    let program = executable.display().to_string().replace('\'', "''");
    format!(
        "$f = New-Object -ComObject HNetCfg.FwPolicy2; $now = $f.CurrentProfileTypes; \"profiles $now\"; \
         foreach ($p in 1, 2, 4) {{ if (($now -band $p) -and $f.FirewallEnabled($p)) {{ \"guarded $p\" }} }}; \
         $f.Rules | Where-Object {{ $_.Enabled -and $_.Direction -eq 1 -and $_.ApplicationName -eq '{program}' }} | \
         ForEach-Object {{ \"rule $($_.Action) $($_.Profiles)\" }}"
    )
}

fn judged(answer: &str) -> Firewall {
    let bits = |word: &str| word.parse::<u32>().unwrap_or(0);
    let (mut is_known, mut guarded, mut allowed, mut refused) = (false, 0, 0, 0);
    for line in answer.lines() {
        match line.split_whitespace().collect::<Vec<_>>().as_slice() {
            ["profiles", _] => is_known = true,
            ["guarded", profile] => guarded |= bits(profile),
            ["rule", action, profiles] if *action == BLOCKED => refused |= bits(profiles),
            ["rule", _, profiles] => allowed |= bits(profiles),
            _ => {}
        }
    }
    if !is_known {
        Firewall::Unknown
    } else if guarded & refused != 0 {
        Firewall::Blocked
    } else if guarded & !allowed == 0 {
        Firewall::Open
    } else {
        Firewall::NoRule
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::runner::fake::FakeRunner;

    const EVERY_PROFILE: &str = "2147483647";

    fn program() -> &'static Path {
        Path::new("C:\\Users\\Ada O'Neil\\Flaccy Server\\flaccy-server.exe")
    }

    #[test]
    fn a_rule_counts_only_for_the_networks_this_computer_is_on() {
        assert_eq!(judged("profiles 2\r\nguarded 2\r\n"), Firewall::NoRule);
        assert_eq!(judged(&format!("profiles 2\nguarded 2\nrule 1 {EVERY_PROFILE}\n")), Firewall::Open);
        assert_eq!(judged("profiles 4\nguarded 4\nrule 1 2\n"), Firewall::NoRule, "allowed on private networks, on a public one now");
        assert_eq!(judged("profiles 6\nguarded 2\nguarded 4\nrule 1 2\nrule 1 4\n"), Firewall::Open);
    }

    #[test]
    fn a_closed_question_blocks_whatever_else_allows() {
        assert_eq!(judged(&format!("profiles 4\nguarded 4\nrule 1 {EVERY_PROFILE}\nrule 0 4\n")), Firewall::Blocked);
        assert_eq!(judged("profiles 2\nguarded 2\nrule 1 2\nrule 0 4\n"), Firewall::Open, "refused elsewhere only");
    }

    #[test]
    fn a_firewall_that_is_off_is_open_and_a_silent_one_unknown() {
        assert_eq!(judged("profiles 2\n"), Firewall::Open);
        assert_eq!(judged(""), Firewall::Unknown);
        assert_eq!(state(&FakeRunner::default(), program()), Firewall::Unknown);
    }

    #[test]
    fn a_rule_is_known_also_where_the_firewall_is_off_or_the_network_another() {
        let knows = |answer| has_rule(&FakeRunner::default().on("powershell", FakeRunner::ok(answer)), program());
        assert!(knows("profiles 2\nrule 1 2\n") && knows("profiles 4\nguarded 4\nrule 1 2\n"));
        assert!(!knows("profiles 2\n") && !knows("profiles 2\nguarded 2\nrule 0 2\n"), "one that blocks lets nobody in");
        assert!(!has_rule(&FakeRunner::default(), program()));
    }

    #[test]
    fn the_rule_replaces_the_ones_that_refused_and_admits_this_network_and_the_tailnet() {
        let runner = FakeRunner::default().on("administrator cmd.exe", FakeRunner::ok(""));
        open(&runner, program()).unwrap();
        let calls = runner.calls.borrow();
        let (removed, added) = calls[0].split_once(" & ").unwrap();
        assert!(removed.ends_with("delete rule name=all program=\"C:\\Users\\Ada O'Neil\\Flaccy Server\\flaccy-server.exe\""), "{removed}");
        assert_eq!([removed.trim_start_matches("administrator cmd.exe /c "), added], by_hand(program()));
        assert!(added.contains("action=allow") && added.contains("profile=any") && added.contains("remoteip=\"localsubnet,") && added.contains("100.64.0.0/10"), "{added}");
    }

    #[test]
    fn a_name_with_an_apostrophe_stays_one_word_in_the_question() {
        assert!(question(program()).contains("'C:\\Users\\Ada O''Neil\\Flaccy Server\\flaccy-server.exe'"));
    }
}
