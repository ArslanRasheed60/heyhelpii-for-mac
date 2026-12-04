import AVFoundation
import CoreMedia
import Foundation
import Testing

@testable import VoiceKit

@Suite("Chunking")
struct ChunkerTests {
    @Test func emitsOnlyAtOrAboveTheChunkSize() {
        var chunker = PCM16Chunker()
        #expect(chunker.append(Data(count: 2000)) == nil)
        #expect(chunker.append(Data(count: 2799)) == nil)
        #expect(chunker.pendingByteCount == 4799)
        let chunk = chunker.append(Data(count: 1))
        #expect(chunk?.count == 4800)
        #expect(chunker.pendingByteCount == 0)
    }

    @Test func emitsEverythingAccumulatedNotExactly4800() {
        var chunker = PCM16Chunker()
        #expect(chunker.append(Data(count: 3000)) == nil)
        #expect(chunker.append(Data(count: 3000))?.count == 6000)
    }

    @Test func flushHandsOverTheTail() {
        var chunker = PCM16Chunker()
        _ = chunker.append(Data(count: 100))
        #expect(chunker.flush()?.count == 100)
        #expect(chunker.flush() == nil)
    }

    @Test func bytesStayInOrder() {
        var chunker = PCM16Chunker()
        _ = chunker.append(Data([1, 2]))
        let chunk = chunker.append(Data(repeating: 3, count: 4800))
        #expect(chunk?.prefix(3) == Data([1, 2, 3]))
    }
}

@Suite("Capture liveness")
struct LivenessTests {
    @Test func nothingBeforeTheFirstSample() {
        var liveness = CaptureLiveness()
        liveness.beginCapture()
        #expect(liveness.tick(now: 100) == .none)
    }

    @Test func nothingWhenCaptureIsNotDesired() {
        var liveness = CaptureLiveness()
        liveness.beginCapture()
        liveness.sampleDelivered(at: 0)
        liveness.endCapture()
        #expect(liveness.tick(now: 100) == .none)
    }

    @Test func stallIsStrictlyOverOneSecond() {
        var liveness = CaptureLiveness()
        liveness.beginCapture()
        liveness.sampleDelivered(at: 0)
        #expect(liveness.tick(now: 1.0) == .none)
        #expect(liveness.tick(now: 1.5) == .rebuild(attempt: 1, reason: "stall"))
    }

    @Test func ladderSpacesRebuildsAndGivesUpOnce() {
        var liveness = CaptureLiveness()
        liveness.beginCapture()
        liveness.sampleDelivered(at: 0)
        #expect(liveness.tick(now: 1.5) == .rebuild(attempt: 1, reason: "stall"))
        #expect(liveness.tick(now: 2.0) == .none, "under 1.5 s since the last rebuild")
        #expect(liveness.tick(now: 2.5) == .none)
        #expect(liveness.tick(now: 3.0) == .rebuild(attempt: 2, reason: "stall"))
        #expect(liveness.tick(now: 4.5) == .rebuild(attempt: 3, reason: "stall"))
        #expect(liveness.tick(now: 6.0) == .gaveUp)
        #expect(liveness.tick(now: 8.0) == .none, "reported once")
        #expect(liveness.tick(now: 80.0) == .none)
    }

    @Test func audioFlowingAgainResetsTheLadder() {
        var liveness = CaptureLiveness()
        liveness.beginCapture()
        liveness.sampleDelivered(at: 0)
        _ = liveness.tick(now: 1.5)
        _ = liveness.tick(now: 3.0)
        _ = liveness.tick(now: 4.5)
        _ = liveness.tick(now: 6.0)
        #expect(liveness.hasReportedRebuildGaveUp)
        liveness.sampleDelivered(at: 6.2)
        #expect(liveness.tick(now: 6.5) == .none)
        #expect(liveness.rebuildAttempts == 0)
        #expect(!liveness.hasReportedRebuildGaveUp)
        #expect(liveness.tick(now: 8.0) == .rebuild(attempt: 1, reason: "stall"))
    }

    @Test func legacyWindows() {
        var liveness = LegacyCaptureLiveness()
        #expect(liveness.tick(now: 0) == .none)
        #expect(liveness.tick(now: 2.4) == .none)
        #expect(liveness.tick(now: 2.5) == .rebuild)
        #expect(liveness.tick(now: 5.0) == .failOverToBuiltIn)
        #expect(liveness.tick(now: 7.5) == .dead)
        #expect(LegacyCaptureLiveness.deadTransportMessage == "no audio came from the microphone capture")
    }

    @Test func legacyAudibleChunkResets() {
        var liveness = LegacyCaptureLiveness()
        _ = liveness.tick(now: 0)
        #expect(liveness.tick(now: 2.5) == .rebuild)
        liveness.chunk(level: 0.5)
        #expect(liveness.tick(now: 5.0) == .none)
        #expect(liveness.tick(now: 7.5) == .rebuild)
    }
}

@Suite("Bluetooth hold")
struct BluetoothHoldTests {
    @Test func noReplyClosesAtTwentySeconds() {
        var hold = BluetoothHold(startedAt: 10)
        #expect(hold.poll(now: 29.9, replyStarted: false, audioIsPlaying: false) == nil)
        #expect(hold.poll(now: 30, replyStarted: false, audioIsPlaying: false) == .noReply)
    }

    @Test func playedOutNeedsFiveIdleSeconds() {
        var hold = BluetoothHold(startedAt: 0)
        #expect(hold.poll(now: 1, replyStarted: true, audioIsPlaying: true) == nil)
        #expect(hold.poll(now: 2, replyStarted: true, audioIsPlaying: false) == nil)
        #expect(hold.poll(now: 6.9, replyStarted: true, audioIsPlaying: false) == nil)
        #expect(hold.poll(now: 7, replyStarted: true, audioIsPlaying: false) == .playedOut)
    }

    @Test func playingAgainRestartsTheIdleTime() {
        var hold = BluetoothHold(startedAt: 0)
        #expect(hold.poll(now: 1, replyStarted: true, audioIsPlaying: false) == nil)
        #expect(hold.poll(now: 5.9, replyStarted: true, audioIsPlaying: true) == nil)
        #expect(hold.poll(now: 6, replyStarted: true, audioIsPlaying: false) == nil)
        #expect(hold.poll(now: 10.9, replyStarted: true, audioIsPlaying: false) == nil)
        #expect(hold.poll(now: 11, replyStarted: true, audioIsPlaying: false) == .playedOut)
    }

    @Test func hardCap() {
        var hold = BluetoothHold(startedAt: 0)
        #expect(hold.poll(now: 299, replyStarted: true, audioIsPlaying: true) == nil)
        #expect(hold.poll(now: 300, replyStarted: true, audioIsPlaying: true) == .hardCap)
    }

    @Test func logWordsDependOnTheLane() {
        #expect(BluetoothHold.CloseReason.playedOut.logText(lane: .brain) == "the reply played out")
        #expect(BluetoothHold.CloseReason.playedOut.logText(lane: .fullVoice) == "turn played out")
        #expect(BluetoothHold.CloseReason.noReply.logText(lane: .brain) == "no reply came")
        #expect(BluetoothHold.CloseReason.noReply.logText(lane: .fullVoice) == "no response for this hold")
        #expect(BluetoothHold.CloseReason.hardCap.logText(lane: .brain) == "hard cap")
        #expect(BluetoothHold.CloseReason.newPress.logText(lane: .brain) == "a new press")
    }
}

@Suite("Pending chunks")
struct PendingChunksTests {
    @Test func softCapDropsAndLogsOnce() {
        var pending = PendingAudioChunks()
        for _ in 0..<600 {
            let crossed = pending.append(Data(count: 1))
            #expect(!crossed)
        }
        let first = pending.append(Data(count: 1))
        #expect(first, "first overflow logs")
        let second = pending.append(Data(count: 1))
        #expect(!second, "once")
        #expect(pending.chunks.count == 600)
        #expect(pending.drain().count == 600)
        #expect(pending.chunks.isEmpty)
        #expect(!pending.hasLoggedOverflow)
    }
}

@Suite("Microphone selection")
struct MicrophoneSelectionTests {
    private let builtIn = MicrophoneDevice(id: "bi", name: "MacBook Microphone", transport: "bltn")
    private let headset = MicrophoneDevice(id: "bt", name: "AirPods", transport: "blue")
    private let usb = MicrophoneDevice(id: "usb", name: "USB", transport: "usb ")
    private let aggregate = MicrophoneDevice(id: "CADefaultDeviceAggregate-1", name: "Aggregate", transport: "grup")

    @Test func bluetoothIsBlueOrBlea() {
        #expect(headset.isBluetooth)
        #expect(MicrophoneDevice(id: "x", name: "x", transport: "blea").isBluetooth)
        #expect(!usb.isBluetooth)
    }

    @Test func sentinelResolvesToDefaultThenFirst() {
        let all = [usb, builtIn]
        #expect(MicrophoneSelection.resolve(selectedID: MicrophoneSelection.systemDefaultSentinel, devices: all, defaultDeviceID: "bi") == builtIn)
        #expect(MicrophoneSelection.resolve(selectedID: MicrophoneSelection.automaticSentinel, devices: all, defaultDeviceID: nil) == usb)
        #expect(MicrophoneSelection.resolve(selectedID: nil, devices: all, defaultDeviceID: "bi") == builtIn)
    }

    @Test func namedIDThenDefaultThenFirst() {
        let all = [usb, builtIn]
        #expect(MicrophoneSelection.resolve(selectedID: "usb", devices: all, defaultDeviceID: "bi") == usb)
        #expect(MicrophoneSelection.resolve(selectedID: "gone", devices: all, defaultDeviceID: "bi") == builtIn)
        #expect(MicrophoneSelection.resolve(selectedID: "gone", devices: all, defaultDeviceID: "gone2") == usb)
    }

    @Test func aggregatesAreHidden() {
        #expect(MicrophoneSelection.resolve(selectedID: nil, devices: [aggregate, usb], defaultDeviceID: nil) == usb)
        let rows = MicrophoneSelection.options(selectedID: nil, devices: [aggregate, usb])
        #expect(!rows.contains { $0.id == aggregate.id })
    }

    @Test func aMissingDeviceShowsItsRow() {
        let rows = MicrophoneSelection.options(selectedID: "gone", devices: [usb])
        #expect(rows.first?.displayName == "System Default")
        #expect(rows.first?.isSystemDefault == true)
        let missing = rows.last
        #expect(missing?.id == "gone")
        #expect(missing?.displayName == "Unavailable Microphone")
        #expect(missing?.subtitle == "Disconnected")
        #expect(missing?.isAvailable == false)
    }

    @Test func failoverPinsTheBuiltIn() {
        var state = MicrophoneFailoverState()
        let decision = state.decide(failingDevice: headset, devices: [headset, builtIn])
        #expect(
            decision
                == .pinBuiltIn(
                    deviceID: "bi",
                    notice: MicrophoneTroubleNotice(
                        title: "AirPods stopped sending audio", subtitle: "Now using your Mac's built-in mic",
                        showsMicrophoneSettingsAction: false)))
        #expect(state.pinnedDeviceID == "bi")
    }

    @Test func noBuiltInOrItIsTheFailingOneIsIrrecoverableOnce() {
        var state = MicrophoneFailoverState()
        let first = state.decide(failingDevice: builtIn, devices: [builtIn])
        #expect(
            first
                == .irrecoverable(
                    notice: MicrophoneTroubleNotice(
                        title: "MacBook Microphone isn't sending audio", subtitle: "No sound is reaching HeyHelpii",
                        showsMicrophoneSettingsAction: true)))
        #expect(state.decide(failingDevice: builtIn, devices: [builtIn]) == .alreadyReported)
        state.selectionChanged()
        #expect(state.pinnedDeviceID == nil)
        if case .irrecoverable = state.decide(failingDevice: builtIn, devices: [builtIn]) {} else {
            Issue.record("a new selection may report again")
        }
    }

    @Test func unnamedDeviceFallsBackToYourMicrophone() {
        #expect(MicrophoneTroubleNotice.notSendingAudio(device: nil).title == "Your microphone isn't sending audio")
    }
}

@Suite("Settings microphone test")
struct MicrophoneTestModelTests {
    @Test func permissionCopy() {
        var model = MicrophoneTestModel()
        #expect(model.status == "Tap to test selected input")
        model.tap(permission: .undetermined, now: 0)
        #expect(model.status == "Waiting for mic access")
        model.tap(permission: .denied, now: 0)
        #expect(model.status == "Mic access is turned off")
        #expect(!model.isRunning)
    }

    @Test func hearingAtTheThreshold() {
        var model = MicrophoneTestModel()
        model.tap(permission: .granted, now: 0)
        #expect(model.status == "Listening...")
        model.chunk(level: 0.044)
        #expect(model.status == "Listening...")
        model.chunk(level: 0.045)
        #expect(model.status == "Receiving audio")
        model.tick(now: 10)
        #expect(model.status == "Receiving audio", "already heard")
    }

    @Test func givesUpAfter2point2Seconds() {
        var model = MicrophoneTestModel()
        model.tap(permission: .granted, now: 1)
        model.tick(now: 3.1)
        #expect(model.status == "Listening...")
        model.tick(now: 3.2)
        #expect(model.status == "HeyHelpii can't hear you. Try different microphone.")
    }

    @Test func failureAndStop() {
        var model = MicrophoneTestModel()
        model.tap(permission: .granted, now: 0)
        model.failedToStart()
        #expect(model.status == "The mic test didn't start")
        model.tap(permission: .granted, now: 1)
        model.chunk(level: 0.5)
        #expect(model.level > 0)
        model.tap(permission: .granted, now: 2)
        #expect(!model.isRunning)
        #expect(model.level == 0)
        #expect(model.status == "Tap to test selected input")
    }
}

@Suite("Microphone capture controller")
struct MicrophoneCaptureTests {
    final class Chunks: @unchecked Sendable {
        var values: [Int] = []
        var exhausted: [String?] = []
    }

    private func make(
        clock: ManualVoiceClock = ManualVoiceClock()
    ) -> (MicrophoneCapture, FakeMicBackend, ManualTimer, Chunks, TelemetryRecorder) {
        let backend = FakeMicBackend()
        let timer = ManualTimer()
        let telemetry = TelemetryRecorder()
        let capture = MicrophoneCapture(backend: backend, clock: clock, timer: timer, telemetry: telemetry.telemetry)
        let chunks = Chunks()
        capture.onChunk = { chunks.values.append($0.count) }
        capture.onRebuildLadderExhausted = { chunks.exhausted.append($0) }
        return (capture, backend, timer, chunks, telemetry)
    }

    @Test func startsTheWatchdogAtHalfASecond() throws {
        let (capture, _, timer, _, _) = make()
        try capture.start()
        #expect(timer.seconds == 0.5)
        #expect(capture.isRunning)
        capture.stop()
        #expect(timer.stopped)
        #expect(!capture.isRunning)
    }

    @Test func chunksThenFlushesTheTailOnStop() throws {
        let (capture, backend, _, chunks, _) = make()
        try capture.start()
        backend.deliver(Data(count: 4800))
        backend.deliver(Data(count: 1000))
        #expect(chunks.values == [4800])
        capture.stop()
        #expect(chunks.values == [4800, 1000])
        #expect(backend.stops == 1)
    }

    @Test func deliveriesAfterStopAreDropped() throws {
        let (capture, backend, _, chunks, _) = make()
        try capture.start()
        capture.stop()
        backend.deliver(Data(count: 4800))
        #expect(chunks.values.isEmpty)
    }

    @Test func startFailureIsReported() {
        let (capture, backend, _, _, _) = make()
        backend.startFails = true
        #expect(throws: MicrophoneCaptureError.noDevice) { try capture.start() }
        #expect(!capture.isRunning)
    }

    @Test func bluetoothHoldFlushesThenMutesWithSessionOpen() throws {
        let (capture, backend, _, chunks, telemetry) = make()
        backend.device = MicrophoneDevice(id: "bt", name: "AirPods", transport: "blue")
        try capture.start()
        #expect(capture.isCapturingFromBluetoothDevice)
        backend.deliver(Data(count: 100))
        capture.muteDeliveriesHoldingSession()
        #expect(chunks.values == [100])
        backend.deliver(Data(count: 9600))
        #expect(chunks.values == [100], "muted")
        #expect(capture.isRunning, "the session stays open")
        #expect(backend.stops == 0)
        #expect(telemetry.logs.contains { $0.contains("keeping the Bluetooth capture session open") })
    }

    @Test func aStallRebuildsAndTheLadderReportsTheDeviceOnce() throws {
        let clock = ManualVoiceClock()
        let (capture, backend, timer, chunks, telemetry) = make(clock: clock)
        try capture.start()
        backend.deliver(Data(count: 10))
        var seconds = 0.0
        for _ in 0..<40 {
            seconds += 0.5
            clock.set(seconds)
            timer.tick?()
        }
        #expect(backend.stops == 3, "three rebuilds")
        #expect(backend.starts.count == 4, "the start and three rebuilds")
        #expect(chunks.exhausted == ["USB Mic"], "gave up once")
        #expect(telemetry.eventNames.filter { $0 == VoiceAnalyticsEvent.micCaptureRebuild }.count == 3)
        #expect(telemetry.eventNames.filter { $0 == VoiceAnalyticsEvent.micCaptureRebuildGaveUp }.count == 1)
    }

    @Test func aFailedRebuildIsReported() throws {
        let clock = ManualVoiceClock()
        let (capture, backend, timer, _, telemetry) = make(clock: clock)
        try capture.start()
        backend.deliver(Data(count: 10))
        backend.startFails = true
        clock.set(1.5)
        timer.tick?()
        #expect(telemetry.eventNames.contains(VoiceAnalyticsEvent.micCaptureRebuildFailed))
    }

    @Test func aPinMovesARunningCaptureAndSticks() throws {
        let (capture, backend, _, _, _) = make()
        backend.devices = [MicrophoneDevice(id: "bi", name: "Built-in", transport: "bltn")]
        try capture.start()
        capture.pin(deviceID: "bi")
        #expect(backend.starts.last == "bi")
        #expect(capture.device?.id == "bi")
        capture.stop()
        try capture.start()
        #expect(backend.starts.last == "bi", "the override holds for later starts")
    }

    @Test func runtimeErrorsAreCounted() throws {
        let (capture, backend, _, _, telemetry) = make()
        try capture.start()
        backend.onRuntimeError?("boom")
        #expect(telemetry.eventNames.contains(VoiceAnalyticsEvent.micCaptureRuntimeError))
    }
}

@Suite("Audio conversion, with synthesized buffers only")
struct ConversionTests {
    @Test func outputCapacityScalesAndAdds32() {
        #expect(FormatKeyedAudioConverter.outputCapacity(frames: 480, sourceRate: 48000, targetRate: 24000) == 272)
        #expect(FormatKeyedAudioConverter.outputCapacity(frames: 2400, sourceRate: 24000, targetRate: 24000) == 2432)
    }

    @Test func sameRateFloatBecomesPCM16() throws {
        let converter = FormatKeyedAudioConverter()
        let data = try #require(converter.convert(floatBuffer(sampleRate: 24000, frames: 2400)))
        #expect(data.count == 4800)
        let samples = VoiceAudioMath.floatSamples(pcm16: data)
        expectClose(Double(samples[1200]), 0.25, tolerance: 0.001)
    }

    @Test func resamplesToTwentyFourKilohertz() throws {
        let converter = FormatKeyedAudioConverter()
        var bytes = 0
        for _ in 0..<10 {
            bytes += converter.convert(floatBuffer(sampleRate: 48000, frames: 4800))?.count ?? 0
        }
        bytes += converter.finish()?.count ?? 0
        // 48000 frames at 48 kHz is one second, 24000 frames, 48000 bytes. A resampler keeps a small delay.
        #expect(abs(bytes - 48000) < 1200, "got \(bytes)")
    }

    @Test func rebuildsWhenTheSourceFormatChanges() throws {
        let converter = FormatKeyedAudioConverter()
        _ = converter.convert(floatBuffer(sampleRate: 24000, frames: 2400))
        let data = try #require(converter.convert(floatBuffer(sampleRate: 48000, frames: 4800)))
        #expect(abs(data.count - 4800) < 1200, "got \(data.count)")
    }

    @Test func emptyBufferGivesNothing() {
        let converter = FormatKeyedAudioConverter()
        #expect(converter.convert(floatBuffer(sampleRate: 24000, frames: 0)) == nil)
    }

    @Test func readsASynthesizedCaptureSampleBuffer() throws {
        // lpcm, 24000 Hz, 1 channel, 32-bit float, little endian, interleaved: the playback output settings.
        var description = AudioStreamBasicDescription(
            mSampleRate: 24000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1,
            mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        #expect(
            CMAudioFormatDescriptionCreate(
                allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                extensions: nil, formatDescriptionOut: &format) == noErr)
        let frames = 480
        var samples = [Float](repeating: 0.5, count: frames)
        var block: CMBlockBuffer?
        #expect(
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: frames * 4, blockAllocator: nil, customBlockSource: nil,
                offsetToData: 0, dataLength: frames * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
                == noErr)
        let blockBuffer = try #require(block)
        _ = samples.withUnsafeMutableBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: frames * 4)
        }
        var sampleBuffer: CMSampleBuffer?
        let formatDescription = try #require(format)
        #expect(
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: blockBuffer, formatDescription: formatDescription, sampleCount: frames,
                presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sampleBuffer) == noErr)
        let readySampleBuffer = try #require(sampleBuffer)
        let pcm = try #require(CaptureSampleBufferReader.pcmBuffer(from: readySampleBuffer))
        #expect(pcm.frameLength == 480)
        #expect(pcm.format.sampleRate == 24000)
        let data = try #require(FormatKeyedAudioConverter().convert(pcm))
        #expect(data.count == 960)
        expectClose(VoiceAudioMath.level(pcm16: data), 1.0, "0.5 rms clamps")
    }

    @Test func pcm16ChunkBecomesAFloatBuffer() throws {
        let buffer = try #require(VoicePCMBuffers.float32Buffer(pcm16: constantPCM16(frames: 100, amplitude: 0.5)))
        #expect(buffer.frameLength == 100)
        #expect(buffer.format.sampleRate == 24000)
        expectClose(Double(buffer.floatChannelData![0][50]), 0.5, tolerance: 0.001)
        #expect(VoicePCMBuffers.float32Buffer(pcm16: Data()) == nil)
    }
}

@Suite("WAV")
struct WAVTests {
    @Test func headerIsCanonical() {
        let wav = VoiceWAV.file(pcm16: Data(count: 480))
        #expect(wav.count == 44 + 480)
        #expect(wav.prefix(4) == Data("RIFF".utf8))
        #expect(wav[8..<12] == Data("WAVE".utf8))
        #expect(wav[36..<40] == Data("data".utf8))
        let rate = wav[24..<28].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(UInt32(littleEndian: rate) == 24000)
        let size = wav[40..<44].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        #expect(UInt32(littleEndian: size) == 480)
    }
}
