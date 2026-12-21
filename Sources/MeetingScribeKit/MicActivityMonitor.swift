import Foundation
import CoreAudio

/// Watches every input audio device for `kAudioDevicePropertyDeviceIsRunningSomewhere`
/// and reports a single coalesced "is any microphone live" Bool. This is the same signal
/// behind the orange mic dot macOS shows: it flips when any process starts or stops using
/// an input device, without needing to know which process.
public final class MicActivityMonitor {
    public var onChange: ((Bool) -> Void)?
    public private(set) var isLive: Bool = false

    private let queue = DispatchQueue(label: "meeting-scribe.mic-activity")
    private var listened: [AudioDeviceID] = []
    private var deviceListAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    private var runningAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    public init() {}

    public func start() {
        installDeviceListeners()
        // React to devices appearing/disappearing (AirPods connect, etc.) by re-listening.
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &deviceListAddress, queue) { [weak self] _, _ in
            self?.installDeviceListeners()
        }
        recompute()
    }

    public func stop() {
        for dev in listened {
            AudioObjectRemovePropertyListenerBlock(dev, &runningAddress, queue, { _, _ in })
        }
        listened.removeAll()
    }

    private func installDeviceListeners() {
        let inputs = inputDeviceIDs()
        for dev in inputs where !listened.contains(dev) {
            AudioObjectAddPropertyListenerBlock(dev, &runningAddress, queue) { [weak self] _, _ in
                self?.recompute()
            }
            listened.append(dev)
        }
        recompute()
    }

    private func recompute() {
        let live = inputDeviceIDs().contains { isRunning($0) }
        if live != isLive {
            isLive = live
            DispatchQueue.main.async { [weak self] in self?.onChange?(live) }
        }
    }

    private func inputDeviceIDs() -> [AudioDeviceID] {
        var size: UInt32 = 0
        var addr = deviceListAddress
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { hasInputStreams($0) }
    }

    private func hasInputStreams(_ dev: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(dev, &addr, 0, nil, &size) == noErr else { return false }
        return size > 0
    }

    private func isRunning(_ dev: AudioDeviceID) -> Bool {
        var addr = runningAddress
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &value) == noErr else { return false }
        return value != 0
    }
}
