//! The programs Flaccy hands work to, such as yt-dlp and ffmpeg: where they are, and what their failures mean.

use std::path::PathBuf;

/// Where `name` is installed: on the path, or in the folders a service started without one still finds.
pub fn resolve_tool(name: &str) -> Option<PathBuf> {
    let name = format!("{name}{}", std::env::consts::EXE_SUFFIX);
    if let Some(paths) = std::env::var_os("PATH") {
        for dir in std::env::split_paths(&paths) {
            let candidate = dir.join(&name);
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    let fallbacks = [
        dirs::home_dir().map(|h| h.join(".local/bin").join(&name)),
        Some(PathBuf::from("/usr/local/bin").join(&name)),
        Some(PathBuf::from("/opt/homebrew/bin").join(&name)),
        Some(PathBuf::from("/usr/bin").join(&name)),
    ];
    fallbacks.into_iter().flatten().find(|p| p.is_file())
}

/// What a person reads when yt-dlp fails, from the last error it printed.
pub fn yt_dlp_error(stderr: &str) -> String {
    let raw = stderr
        .lines()
        .rev()
        .find_map(|line| line.trim().strip_prefix("ERROR: "))
        .map(strip_extractor_prefix)
        .unwrap_or_else(|| "yt-dlp stopped without saying why — see the log".to_string());
    if raw.contains("Sign in to confirm")
        || raw.contains("not a bot")
        || raw.contains("HTTP Error 403")
    {
        return "YouTube blocked the request — updating yt-dlp usually fixes this".to_string();
    }
    if raw.contains("Unsupported URL") {
        return "This link isn't supported".to_string();
    }
    let mut message: String = raw.chars().take(200).collect();
    if message.len() < raw.len() {
        message.push('…');
    }
    message
}

/// Turns "[youtube] dQw4w9WgXcQ: Video unavailable" into "Video unavailable".
fn strip_extractor_prefix(line: &str) -> String {
    if !line.starts_with('[') {
        return line.to_string();
    }
    line.split_once("] ")
        .and_then(|(_, rest)| rest.split_once(": "))
        .map(|(_, message)| message.to_string())
        .unwrap_or_else(|| line.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn yt_dlp_error_maps_bot_check() {
        let stderr = "WARNING: x\nERROR: Sign in to confirm you're not a bot.";
        assert_eq!(
            yt_dlp_error(stderr),
            "YouTube blocked the request — updating yt-dlp usually fixes this"
        );
    }

    #[test]
    fn yt_dlp_error_falls_back_to_last_error_line() {
        assert_eq!(
            yt_dlp_error("ERROR: Video unavailable"),
            "Video unavailable"
        );
        assert_eq!(
            yt_dlp_error("ERROR: [youtube] 00000000000: Video unavailable"),
            "Video unavailable"
        );
        assert_eq!(
            yt_dlp_error(""),
            "yt-dlp stopped without saying why — see the log"
        );
    }
}
