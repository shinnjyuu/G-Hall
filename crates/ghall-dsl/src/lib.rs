//! G-Hall v1 scene and score compiler.
pub mod bank;
mod expression;
mod score;
mod syntax;
mod validate;

use ghall_dsp::{Action, Event, Performance, RenderPlan, excitation_seed};
pub use score::{Clock, PPQ};
use std::{collections::BTreeMap, sync::Arc};
pub use syntax::{Diagnostic, Span};
pub use validate::{Conductor, Player};

pub struct Project {
    pub clock: Clock,
    pub players: Vec<Player>,
    pub conductor: Option<Conductor>,
    pub alternate: Arc<Performance>,
    pub plans: Vec<RenderPlan>,
    /// Asset references never enter the DSP plan or the seed.
    pub visuals: BTreeMap<String, String>,
}

impl Project {
    pub fn is_live(&self) -> bool {
        self.plans[0].performance.expression.is_some()
    }

    pub fn select_live(&mut self, live: bool) {
        if self.is_live() != live {
            let previous = Arc::clone(&self.plans[0].performance);
            for plan in &mut self.plans {
                plan.performance = Arc::clone(&self.alternate);
            }
            self.alternate = previous;
        }
    }
}

pub fn compile(source: &str) -> Result<Project, Diagnostic> {
    compile_with_plan_limit(source, usize::MAX)
}

/// Reject oversized batches before expanding the room × microphone product.
/// The offline renderer processes one plan at a time, the real-time host
/// keeps the entire bank active.
pub fn compile_with_plan_limit(source: &str, limit: usize) -> Result<Project, Diagnostic> {
    let lines = syntax::scan(source);
    let doc = syntax::parse(lines)?;
    let project = validate::validate(&doc)?;
    if project.rooms.len().saturating_mul(project.mics.len()) > limit {
        return Err(doc
            .one("batch")?
            .get("rooms")?
            .error("E_RANGE", format!("房间与机位的组合数超过实时上限 {limit}")));
    }
    let clock = project.clock;
    let mut events = Vec::with_capacity(project.notes.len() * 2);
    for (index, n) in project.notes.iter().enumerate() {
        let seed = excitation_seed(
            clock.seed,
            &project.instruments[n.source].id,
            n.voice,
            n.tick,
            n.pitch,
            n.index,
        );
        let on = Event {
            frame: clock.frame(n.tick),
            note: index as u32,
            source: n.source,
            action: Action::On {
                pitch: n.pitch,
                velocity: n.velocity,
                seed,
            },
        };
        events.push(on);
        events.push(Event {
            frame: clock.frame(n.tick + n.duration as u64),
            action: Action::Off,
            ..on
        });
    }
    events.sort_by_key(|e| (e.frame, matches!(e.action, Action::On { .. }), e.note));
    let score_frames = clock.frame(clock.ticks());
    let lab = Performance {
        rate: clock.rate,
        score_frames,
        frames: score_frames + (clock.tail_ms as u64 * clock.rate as u64 + 500) / 1000,
        instruments: project.instruments,
        events,
        expression: None,
    };
    let live = expression::ExpressionPlanner::new(clock, project.expression_seed)
        .expand(&lab, &project.notes);
    let (performance, alternate) = if project.live {
        (live, lab)
    } else {
        (lab, live)
    };
    let performance = Arc::new(performance);
    let mut plans = Vec::new();
    for room in project.rooms {
        for mic in &project.mics {
            plans.push(RenderPlan {
                room: room.clone(),
                mic: mic.clone(),
                performance: Arc::clone(&performance),
            });
        }
    }
    Ok(Project {
        clock,
        plans,
        players: project.players,
        conductor: project.conductor,
        alternate: Arc::new(alternate),
        visuals: project.visuals,
    })
}
