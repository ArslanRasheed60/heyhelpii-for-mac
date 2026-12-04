// CursorLayers: how every companion state is drawn, on top of CursorMotionKit's logic.
//
// Pure value types, directly testable:
// ThinkingDotsGeometry, ThinkingDotsTimeline   joined shape, orbit poses, keyframe tables
// WaveformBarsGeometry, VoiceWaveformHistory   bar sizes, level curve, idle breath
// CursorBodyGates, CursorTriangleStyle         which piece shows, resting style and glow
// PowerUpWiggle, BubbleTextLayout, GuidedTargetGeometry, PermissionCoachScript
//
// Core Animation, no window needed (each takes the layers it animates and an injected scheduler):
// ThinkingDotsLayers, WaveformBarsLayers, FlightTriangleLayers, GuidedTargetPulseLayers,
// NotchDwellRingLayers, VoiceWaveformLayers, ShimmerSweepLayers, FloatLayerAnimator, MoverAnimationBuilder
//
// AppKit and SwiftUI hosts:
// OverlayCursorStageView, OverlayCursorMoverView, OverlayCursorStageSet (applies CursorLayerCommand)
// CursorOverlayController (one per display)
// OverlayWindow, DetachedCursorClickPanel, OverlayWindowManager (applies OverlayWindowLifecycle.Command)
import SwiftUI

/// `SwiftUI.State` under a name the Command Line Tools SDK cannot confuse with its same-named macro.
typealias ViewState<Value> = SwiftUI.State<Value>
