//! Running the server: open the state, start the background tasks, listen, and stop cleanly.
//!
//! `flaccy-server serve` and the embedded server both call [`run`], so they cannot drift apart.

use axum::Router;
use flaccy_library::logger;
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::net::TcpListener;
use tokio::sync::oneshot;

use crate::config::Config;
use crate::lan_identity::LanIdentity;
use crate::lastfm;
use crate::maintenance;
use crate::native;
use crate::net::guard::ConnectionAddr;
use crate::net::{self, descriptors, lan, AllowedHosts, ConnectionLimits, EasyHandle, EasyListener, Limits, TailnetAddresses};
use crate::nightly;
use crate::reach::{self, DeviceReach, LocalReach};
use crate::refresh;
use crate::shutdown::{self, StopSignal};
use crate::state::{AppState, OpenOptions};

/// The address the configuration file defaults to; any other value is honoured as the only bind address.
const DEFAULT_ADDRESS: &str = "127.0.0.1";
const DEFAULT_FFMPEG: &str = "ffmpeg";
const FFMPEG_VARIABLE: &str = "FLACCY_SERVER_FFMPEG";

/// What `serve` tells a person whose port is taken.
pub(crate) const CONFIG_FILE_PORT_ADVICE: &str = "set a different `port` in the configuration file.";

/// What differs between `serve` and an embedded server.
pub(crate) struct Settings {
    pub open: OpenOptions,
    pub warn_without_account: bool,
    pub port_advice: &'static str,
}

/// What a caller learns once the server accepts connections.
pub(crate) struct Online {
    pub state: AppState,
    pub addresses: EasyHandle,
    /// Set while the server shares on the local network.
    pub lan: Option<LanIdentity>,
}

impl Online {
    /// The address and pin a device on this network uses, while the server shares here and has a local address.
    pub fn local_reach(&self) -> Option<LocalReach> {
        self.state.0.addresses.local_reach(&self.state.0.config)
    }

    /// What a new device is told: the tailnet first, this network next, loopback when there is nothing else.
    pub fn device_reach(&self) -> Option<DeviceReach> {
        self.state.0.addresses.device_reach(&self.state.0.config)
    }
}

/// The names the local network certificate lists; devices check the key, so these only keep strict TLS stacks content.
pub(crate) fn certificate_names(config: &Config) -> Vec<String> {
    let (name, _) = reach::bonjour_source(config);
    std::iter::once("localhost".to_owned()).chain(lan::bonjour_name(&name)).collect()
}

/// The program that converts audio: `FLACCY_SERVER_FFMPEG`, else the one winget installed, else `ffmpeg` from the `PATH`.
pub(crate) fn ffmpeg_program() -> String {
    std::env::var(FFMPEG_VARIABLE).ok().or_else(ffmpeg_from_winget).unwrap_or_else(|| DEFAULT_FFMPEG.to_owned())
}

/// Where winget puts ffmpeg on Windows. A server that starts at sign-in has the `PATH` of that moment, so it would not
/// find a program installed since.
fn ffmpeg_from_winget() -> Option<String> {
    let link = dirs::data_local_dir().filter(|_| cfg!(windows))?.join(r"Microsoft\WinGet\Links\ffmpeg.exe");
    link.is_file().then(|| link.display().to_string())
}

/// Opens the state, runs the background tasks and serves until `stop` is raised, then closes the databases.
/// The caller holds the data-folder lock for as long as this runs. `online` is told once the listener is bound.
pub(crate) async fn run(
    config: Config,
    settings: Settings,
    stop: StopSignal,
    online: Option<oneshot::Sender<Online>>,
) -> Result<(), String> {
    let state = AppState::open_with(config, settings.open).await?;
    if settings.warn_without_account && state.credentials().is_none() {
        logger::warn(
            "server",
            "no account exists yet, so every OpenSubsonic login will be refused; run `flaccy-server password set` or `flaccy-server key add <name>` in another terminal, and `flaccy-server enroll --user <name>` to add a Flaccy device",
        );
    }
    let background = [
        tokio::spawn(refresh::keep_current(state.clone())),
        tokio::spawn(nightly::keep_backed_up(state.clone())),
        tokio::spawn(lastfm::run(state.clone())),
        tokio::spawn(maintenance::keep_tidy(state.clone())),
        tokio::spawn(crate::loudness::keep_measured(state.clone())),
        tokio::spawn(crate::lookups::keep_looked_up(state.clone())),
        state.0.live.shutdown_on(stop.clone()),
    ];
    let outcome = if state.0.config.address == DEFAULT_ADDRESS {
        serve_easy(state.clone(), &stop, online, settings.port_advice).await
    } else {
        serve_on_address(state.clone(), &stop).await
    };
    for task in &background {
        task.abort();
    }
    #[cfg(feature = "music-videos")]
    state.0.videos.stop();
    shutdown::close_databases(&state).await;
    outcome
}

async fn serve_easy(
    state: AppState,
    stop: &StopSignal,
    online: Option<oneshot::Sender<Online>>,
    port_advice: &str,
) -> Result<(), String> {
    let port = state.0.config.port;
    let identity = local_identity(&state.0.config);
    let sharing_locally = identity.is_some();
    logger::info(
        "server",
        if sharing_locally {
            "the `address` setting is superseded by tailnet binding: the server listens on loopback, this machine's tailnet addresses and, because `lan` is on, its local network addresses over TLS"
        } else {
            "the `address` setting is superseded by tailnet binding: the server listens on loopback and this machine's tailnet addresses; set `address` to another value to bind only that address"
        },
    );
    let listener = EasyListener::bind_with(port, sharing_locally).await.map_err(|err| {
        format!(
            "Could not listen on port {port}: {err}. Another program may be using that port; {port_advice}"
        )
    })?;
    let addresses = listener.handle();
    let hosts = AllowedHosts::new(&state.0.config.hosts, addresses.tailnet());
    let app = native::app(state.clone(), hosts);
    let tls = identity.as_ref().map(LanIdentity::acceptor);
    let announced = identity.as_ref().map(|identity| tokio::spawn(announce(state.clone(), addresses.clone(), identity.pin().to_owned())));
    state.0.addresses.follow(addresses.clone(), identity.as_ref().map(|identity| identity.pin().to_owned()));
    if let Some(online) = online {
        let _ = online.send(Online { state, addresses, lan: identity });
    }
    let outcome = serve_connections(listener, app, stop, tls).await;
    if let Some(announced) = announced {
        announced.abort();
    }
    outcome
}

/// Tells the local network about this server for as long as the task runs.
async fn announce(state: AppState, addresses: EasyHandle, pin: String) {
    let config = state.0.config.clone();
    let name = state.server_name().to_owned();
    net::advert::keep_announced(name, addresses, move |bound| {
        let (name, answers) = reach::bonjour_source(&config);
        reach::local_reach(bound, &name, answers, &pin)
    })
    .await;
}

/// The key and certificate devices on this network pin, when `lan` is on. A key that cannot be read or made stops
/// sharing on this network only: the tailnet and loopback still serve, and `doctor` names the key file.
fn local_identity(config: &Config) -> Option<LanIdentity> {
    if !config.shares_on_local_network() {
        return None;
    }
    match LanIdentity::load_or_create(&config.data_dir(), &certificate_names(config)) {
        Ok(identity) => Some(identity),
        Err(message) => {
            logger::error("server", &format!("not sharing on this network: {message}"));
            None
        }
    }
}

async fn serve_on_address(state: AppState, stop: &StopSignal) -> Result<(), String> {
    let address = state.0.config.listen_address();
    logger::warn(
        "server",
        &format!(
            "`address` is {}, so the server listens only on {address} and not on the tailnet; list the host names clients use under `hosts`, or remove `address` to listen on loopback and the tailnet",
            state.0.config.address
        ),
    );
    let listener = TcpListener::bind(&address).await.map_err(|err| {
        format!(
            "Could not listen on {address}: {err}. Another program may be using that port; set a different `port` in the configuration file, or `address` if this machine does not own that address."
        )
    })?;
    logger::info("server", &format!("listening on http://{address}"));
    let hosts = AllowedHosts::new(&state.0.config.hosts, TailnetAddresses::default());
    serve_connections(listener, native::app(state, hosts), stop, None).await
}

async fn serve_connections<L>(listener: L, app: Router, stop: &StopSignal, tls: Option<tokio_rustls::TlsAcceptor>) -> Result<(), String>
where
    L: axum::serve::Listener,
    L::Io: AsyncRead + AsyncWrite + Unpin + Send + 'static,
    L::Addr: ConnectionAddr + std::fmt::Debug,
{
    let draining = stop.clone();
    let limits = Limits::default();
    descriptors::prepare(&limits);
    let server = net::serve(listener, app, ConnectionLimits::new(limits), tls, async move { draining.raised().await });
    match shutdown::run_until_stopped(server, stop, shutdown::GRACE).await {
        Some(result) => result.map_err(|err| format!("The server stopped: {err}. Start it again with `flaccy-server serve`; if this repeats, check the log in the data folder.")),
        None => {
            logger::warn(
                "server",
                &format!("open requests were still running {} seconds after the stop request; closing them", shutdown::GRACE.as_secs()),
            );
            Ok(())
        }
    }
}
