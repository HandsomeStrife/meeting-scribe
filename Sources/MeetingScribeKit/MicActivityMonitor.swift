import Foundation
import CoreAudio

/// Watches every input audio device for `kAudioDevicePropertyDeviceIsRunningSomewhere`
/// and reports a single coalesced "is any microphone live" Bool. This is the same signal
/// behind the orange mic dot macOS shows: it flips when any process starts or stops using
/// an input device, without needing to know which process.
///
/// All mutable state is confined to `queue`; `onChange` is delivered on the main queue.
/// Listener blocks are retained so they can be removed by identity in `stop()`.
public final class MicActivityMonitor {
    public var onChange: ((Bool) -> Void)?

    private let queue = DispatchQueue(label: "meeting-scribe.mic-activity")
    private var deviceListeners: [AudioDeviceID: AudioObjectPropertyListenerBlock] = [:]
    private var deviceListBlock: AudioObjectPropertyListenerBlock?
    private var _isLive = false

    private var deviceListAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    private var runningAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)

    public init() {}

    /// The last coalesced live state. Safe to read from any thread.
    public var isLive: Bool { queue.sync { _isLive } }

    public func start() {
        queue.async { [weak self] in
            guard let self, self.deviceListBlock == nil else { return }
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                // Invoked on `queue`: the device set changed, re-listen.
                self?.installDeviceListeners()
            }
            self.deviceListBlock = block
            var addr = self.deviceListAddress
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, self.queue, block)
            self.installDeviceListeners()
            self.recompute()
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            if let block = self.deviceListBlock {
                var addr = self.deviceListAddress
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, self.queue, block)
                self.deviceListBlock = nil
            }
            var running = self.runningAddress
            for (dev, block) in self.deviceListeners {
                AudioObjectRemovePropertyListenerBlock(dev, &running, self.queue, block)
            }
            self.deviceListeners.removeAll()
        }
    }

    // MARK: - queue-confined internals

    private func installDeviceListeners() {
        for dev in inputDeviceIDs() where deviceListeners[dev] == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.recompute()
            }
            var running = runningAddress
            AudioObjectAddPropertyListenerBlock(dev, &running, queue, block)
            deviceListeners[dev] = block
        }
        recompute()
    }

    private func recompute() {
        let live = inputDeviceIDs().contains { isRunning($0) }
        guard live != _isLive else { return }
        _isLive = live
        DispatchQueue.main.async { [weak self] in self?.onChange?(live) }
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
