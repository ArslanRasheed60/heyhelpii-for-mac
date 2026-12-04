// CursorMotionKit: how the companion moves, hides and owns its position, without AppKit.
//
// Pure value types, directly testable:
//   MoverMotion, CursorSpring               additive spring steps, plans, retarget
//   PointingFlightPath, TimerFlight,        flight arcs and poses, shared with the pen
//   UndockFlight
//   CursorDisplay, CursorPlacement,         coordinates, follow offset, park and exit points, panel placement
//   CursorAdjacentPanelPlacement(s)
//   ShakeDetector, CursorVisibilityInputs,  decisions
//   SystemCursorVisibilityLogic,
//   FullscreenProbeSnapshot
//   StandInFlightVisuals, DetachedLookPlan  what layers animate, as data
//
// Stateful logic, confined to one thread, with an injected clock, timers and randomness (CursorScheduling):
//   CursorOverlayMachine       one per display: pointer tick, every flow, pen operations. Reads companion snapshots.
//   CursorPerformanceController  owned by the machine: mover motions and stand-in state. Emits CursorLayerCommand.
//   CompanionCursorModel       one per app: dock, undock, goodbye, detach, reattach, persisted flags.
//   PointerEventSource, SystemCursorVisibilityMonitor, OverlayWindowLifecycle   behind small injected system protocols.
//
// Wiring: create the machine, set `output`, attach stages through `performance.stageDidAttach(_:)`, call `appear()`, register
// `penOverlay` with the pen hand-off. Apply `.layer` outputs to the stages, read `state` and `visibilityInputs` for the rest.
// Send `CompanionCursorModel.onStateChange` to each machine's `update(companion:)`, and route `.requestDetach` and
// `.undockFlightFinished` back to the model. `ManualCursorScheduler` is a virtual clock for tests in any dependent package.
