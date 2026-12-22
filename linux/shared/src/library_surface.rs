//! Mirrors `Core/FlaccyCore/Sources/FlaccyCore/Library/LibrarySurface.swift`.
//!
//! Which launch chrome a client shows is one routing decision in tested shared
//! logic, not two booleans derived at delivery time — the frozen-1%-ring bug
//! was a routing bug.

use serde::{Deserialize, Serialize};

use crate::enrichment_job::{Activity, JobProgress};
use crate::load_progress::LoadProgress;

#[derive(Clone, Copy, PartialEq, Eq, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Surface {
    None,
    Ambient,
    Debut,
}

/// How long a background job must be visibly working before it earns an
/// ambient line, so a relaunch that finds nothing due never flashes one.
pub const AMBIENT_GRACE: f64 = 0.25;

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub struct SurfaceRouter {
    debut_latched: bool,
}

impl SurfaceRouter {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn route(
        &mut self,
        load: &LoadProgress,
        job: &JobProgress,
        debut_completed: bool,
        has_library: bool,
        elapsed: f64,
    ) -> Surface {
        if !debut_completed && !has_library && (load.phase.blocks_library() || self.debut_latched) {
            self.debut_latched = true;
            return Surface::Debut;
        }
        if self.debut_latched && !debut_completed && !has_library {
            return Surface::Debut;
        }
        if load.is_active() && has_library {
            return Surface::Ambient;
        }
        if job.activity == Activity::Running || job.activity.is_paused() {
            if job.completed_this_run >= 1 && elapsed >= AMBIENT_GRACE {
                return Surface::Ambient;
            }
            return Surface::None;
        }
        Surface::None
    }

    /// True from the moment the debut goes up until it is released, so also
    /// after it has stepped aside for a library that can be browsed. The
    /// director is moved on for as long as this holds, whichever surface is
    /// showing: moved on only under `Debut`, the show never reaches its end.
    pub fn debut_is_pending(&self) -> bool {
        self.debut_latched
    }

    /// Called once the show is over, and when a build produced no albums. Only
    /// a client that calls the debut completed keeps it away for good: after a
    /// build with nothing to show, the next one of a still empty library raises
    /// it again.
    pub fn release_debut(&mut self) {
        self.debut_latched = false;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::enrichment_job::Scope;
    use crate::load_progress::LoadPhase;

    fn scanning() -> LoadProgress {
        LoadProgress::new(LoadPhase::ReadingTags)
    }

    fn working(completed: usize) -> JobProgress {
        JobProgress {
            activity: Activity::Running,
            scope: Scope::Album,
            remaining: 12,
            completed_this_run: completed,
            ..JobProgress::idle()
        }
    }

    #[test]
    fn relaunch_with_a_library_never_presents_the_debut() {
        let mut router = SurfaceRouter::new();
        let surface = router.route(&scanning(), &JobProgress::idle(), true, true, 10.0);
        assert_eq!(surface, Surface::Ambient);
    }

    #[test]
    fn first_build_presents_the_debut_immediately() {
        let mut router = SurfaceRouter::new();
        let surface = router.route(&scanning(), &JobProgress::idle(), false, false, 0.0);
        assert_eq!(surface, Surface::Debut);
    }

    #[test]
    fn debut_holds_while_there_is_nothing_to_browse() {
        let mut router = SurfaceRouter::new();
        assert_eq!(
            router.route(&scanning(), &JobProgress::idle(), false, false, 0.0),
            Surface::Debut
        );
        assert_eq!(
            router.route(&scanning(), &JobProgress::idle(), false, false, 3.0),
            Surface::Debut
        );
        assert!(router.debut_is_pending());
    }

    /// The regression the user reported by screenshot: the showpiece standing in
    /// front of a library that was already built, playing music behind it. It
    /// steps aside the moment there is something to browse, and stays pending so
    /// the client can offer it rather than impose it.
    #[test]
    fn debut_steps_aside_once_the_library_is_browsable() {
        let mut router = SurfaceRouter::new();
        let _ = router.route(&scanning(), &JobProgress::idle(), false, false, 0.0);
        assert_eq!(
            router.route(
                &LoadProgress::default(),
                &JobProgress::idle(),
                false,
                true,
                1.0
            ),
            Surface::None
        );
        assert!(router.debut_is_pending());
    }

    #[test]
    fn a_build_with_nothing_to_show_leaves_the_next_one_its_debut() {
        let mut router = SurfaceRouter::new();
        let _ = router.route(&scanning(), &JobProgress::idle(), false, false, 0.0);
        router.release_debut();
        let idle = LoadProgress::default();
        assert_eq!(
            router.route(&idle, &JobProgress::idle(), false, false, 0.0),
            Surface::None
        );
        assert_eq!(
            router.route(&scanning(), &JobProgress::idle(), false, false, 0.0),
            Surface::Debut
        );
        assert!(router.debut_is_pending());
    }

    #[test]
    fn releasing_the_debut_clears_its_pending_state() {
        let mut router = SurfaceRouter::new();
        let _ = router.route(&scanning(), &JobProgress::idle(), false, false, 0.0);
        router.release_debut();
        assert!(!router.debut_is_pending());
        assert_eq!(
            router.route(
                &LoadProgress::default(),
                &JobProgress::idle(),
                true,
                true,
                1.0
            ),
            Surface::None
        );
    }

    #[test]
    fn completed_debut_is_never_presented_again() {
        let mut router = SurfaceRouter::new();
        assert_eq!(
            router.route(&scanning(), &JobProgress::idle(), true, false, 0.0),
            Surface::None
        );
    }

    #[test]
    fn ambient_waits_for_the_grace() {
        let mut router = SurfaceRouter::new();
        assert_eq!(
            router.route(&LoadProgress::default(), &working(1), true, true, 0.1),
            Surface::None
        );
        assert_eq!(
            router.route(
                &LoadProgress::default(),
                &working(1),
                true,
                true,
                AMBIENT_GRACE
            ),
            Surface::Ambient
        );
    }

    #[test]
    fn ambient_is_hidden_for_a_job_that_has_completed_nothing() {
        let mut router = SurfaceRouter::new();
        assert_eq!(
            router.route(&LoadProgress::default(), &working(0), true, true, 10.0),
            Surface::None
        );
    }

    #[test]
    fn ambient_appears_after_the_first_completion() {
        let mut router = SurfaceRouter::new();
        assert_eq!(
            router.route(&LoadProgress::default(), &working(1), true, true, 10.0),
            Surface::Ambient
        );
    }

    #[test]
    fn waiting_for_network_keeps_the_ambient_surface() {
        let mut router = SurfaceRouter::new();
        let mut job = working(3);
        job.activity = Activity::WaitingForNetwork;
        assert_eq!(
            router.route(&LoadProgress::default(), &job, true, true, 10.0),
            Surface::Ambient
        );
    }

    #[test]
    fn every_paused_state_keeps_the_ambient_surface() {
        for activity in [
            Activity::WaitingForNetwork,
            Activity::DailyLimit,
            Activity::ServiceUnavailable,
        ] {
            let mut router = SurfaceRouter::new();
            let mut job = working(4);
            job.activity = activity;
            assert_eq!(
                router.route(&LoadProgress::default(), &job, true, true, 12.0),
                Surface::Ambient,
                "{activity:?}"
            );
        }
    }

    #[test]
    fn a_paused_job_that_completed_nothing_stays_out_of_the_way() {
        let mut router = SurfaceRouter::new();
        let mut job = working(0);
        job.activity = Activity::DailyLimit;
        assert_eq!(
            router.route(&LoadProgress::default(), &job, true, true, 60.0),
            Surface::None
        );
    }

    #[test]
    fn needs_entitlement_never_raises_the_ambient_surface() {
        let mut router = SurfaceRouter::new();
        let mut job = working(9);
        job.activity = Activity::NeedsEntitlement;
        assert_eq!(
            router.route(&LoadProgress::default(), &job, true, true, 10.0),
            Surface::None
        );
    }

    #[test]
    fn surface_is_none_when_nothing_is_happening() {
        let mut router = SurfaceRouter::new();
        assert_eq!(
            router.route(
                &LoadProgress::default(),
                &JobProgress::idle(),
                true,
                true,
                10.0
            ),
            Surface::None
        );
    }
}
