// SPDX-License-Identifier: Apache-2.0

import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import OpenBeanKit

/// Feeds decoded 48 kHz mono Float32 PCM from the D3200 BLE stream into the hidden
/// `dev.openbean.mic.bridge` CoreAudio device via a hard-pinned `HALOutput AudioUnit`.
///
/// Also observes `kAudioHardwarePropertyDevices` (to survive `coreaudiod` restarts) and
/// `kAudioDevicePropertyDeviceIsRunningSomewhere` on `dev.openbean.mic.input` (so OpenBean
/// knows whenever another app opens or closes `OpenBean Microphone`).
final class VirtualMicAudioBridge {
    let ring = VirtualMicRingBuffer()

    private var audioUnit: AudioComponentInstance?
    private var bridgeDeviceID: AudioDeviceID?
    private var observedInputDeviceID: AudioDeviceID?
    private var runningFlag = false
    private var devicesListenerInstalled = false
    private var clientListenerInstalled = false

    var onDevicesChanged: (() -> Void)?
    var onClientRunningChanged: ((Bool) -> Void)?

    var bufferedMs: Double { ring.bufferedMs }
    var peakLevel: Float { ring.peakLevel }
    var rmsLevel: Float { ring.rmsLevel }

    var isRunning: Bool {
        guard runningFlag, let au = audioUnit else { return false }
        var isRun: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let err = AudioUnitGetProperty(au, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0, &isRun, &size)
        return err == noErr && isRun != 0 && isPinnedToBridge()
    }

    enum BridgeError: LocalizedError {
        case driverUnavailable
        case audioUnitInitFailed(OSStatus)
        case pinVerificationFailed

        var errorDescription: String? {
            switch self {
            case .driverUnavailable:
                return String(localized: "OpenBean Microphone driver is not ready yet.")
            case let .audioUnitInitFailed(status):
                return String(localized: "Couldn't start the audio bridge (code \(status)).")
            case .pinVerificationFailed:
                return String(localized: "Refused to start audio bridge because the output device could not be locked to OpenBean Mic Bridge.")
            }
        }
    }

    deinit {
        stopMonitoring()
        stop()
    }

    // MARK: - Monitoring CoreAudio Devices & Client Usage

    func startMonitoring() {
        installDevicesListenerIfNeeded()
        rebindInputClientListener()
    }

    func stopMonitoring() {
        removeInputClientListener()
        if devicesListenerInstalled {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListener(
                AudioObjectID(kAudioObjectSystemObject),
                &addr,
                devicesPropertyListener,
                Unmanaged.passUnretained(self).toOpaque()
            )
            devicesListenerInstalled = false
        }
    }

    func isInputClientRunning() -> Bool {
        guard let inputID = VirtualMicDriverInstaller.findDeviceID(uid: VirtualMicDriverInstaller.inputUID) else {
            return false
        }
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let err = AudioObjectGetPropertyData(inputID, &addr, 0, nil, &size, &running)
        return err == noErr && running != 0
    }

    private func installDevicesListenerIfNeeded() {
        guard !devicesListenerInstalled else { return }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectAddPropertyListener(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            devicesPropertyListener,
            Unmanaged.passUnretained(self).toOpaque()
        )
        if status == noErr { devicesListenerInstalled = true }
    }

    fileprivate func handleDevicesChanged() {
        rebindInputClientListener()
        if runningFlag && !isPinnedToBridge() {
            stop()
        }
        onDevicesChanged?()
    }

    fileprivate func handleClientRunningPropertyChanged() {
        onClientRunningChanged?(isInputClientRunning())
    }

    private func rebindInputClientListener() {
        let currentInputID = VirtualMicDriverInstaller.findDeviceID(uid: VirtualMicDriverInstaller.inputUID)
        if currentInputID == observedInputDeviceID, clientListenerInstalled { return }
        removeInputClientListener()
        guard let inputID = currentInputID else { return }

        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectAddPropertyListener(
            inputID,
            &addr,
            clientRunningPropertyListener,
            Unmanaged.passUnretained(self).toOpaque()
        )
        if status == noErr {
            observedInputDeviceID = inputID
            clientListenerInstalled = true
        }
    }

    private func removeInputClientListener() {
        guard clientListenerInstalled, let inputID = observedInputDeviceID else { return }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListener(
            inputID,
            &addr,
            clientRunningPropertyListener,
            Unmanaged.passUnretained(self).toOpaque()
        )
        clientListenerInstalled = false
        observedInputDeviceID = nil
    }

    // MARK: - AudioUnit Bridge Lifecycle

    func start() throws {
        stop()
        ring.clear()

        guard let devID = VirtualMicDriverInstaller.findDeviceID(uid: VirtualMicDriverInstaller.bridgeUID) else {
            throw BridgeError.driverUnavailable
        }

        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let comp = AudioComponentFindNext(nil, &desc) else {
            throw BridgeError.audioUnitInitFailed(kAudioUnitErr_FailedInitialization)
        }

        var au: AudioComponentInstance?
        var err = AudioComponentInstanceNew(comp, &au)
        guard err == noErr, let unit = au else {
            throw BridgeError.audioUnitInitFailed(err)
        }

        func cleanup() {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
        }

        // Output-only HAL unit: enable output bus 0, disable input bus 1
        var one: UInt32 = 1
        var zero: UInt32 = 0
        err = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &one, UInt32(MemoryLayout<UInt32>.size))
        if err != noErr { cleanup(); throw BridgeError.audioUnitInitFailed(err) }
        err = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &zero, UInt32(MemoryLayout<UInt32>.size))
        if err != noErr { cleanup(); throw BridgeError.audioUnitInitFailed(err) }

        // Pin strictly to dev.openbean.mic.bridge (never default speaker!)
        var targetID = devID
        err = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &targetID, UInt32(MemoryLayout<AudioDeviceID>.size))
        if err != noErr { cleanup(); throw BridgeError.audioUnitInitFailed(err) }

        // 48 kHz mono Float32 non-interleaved format
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: UInt32(MemoryLayout<Float>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(MemoryLayout<Float>.size),
            mChannelsPerFrame: 1,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        err = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &asbd, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
        if err != noErr { cleanup(); throw BridgeError.audioUnitInitFailed(err) }

        var callbackStruct = AURenderCallbackStruct(
            inputProc: renderCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        err = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &callbackStruct, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        if err != noErr { cleanup(); throw BridgeError.audioUnitInitFailed(err) }

        err = AudioUnitInitialize(unit)
        if err != noErr { cleanup(); throw BridgeError.audioUnitInitFailed(err) }

        audioUnit = unit
        bridgeDeviceID = devID
        guard isPinnedToBridge() else {
            audioUnit = nil
            bridgeDeviceID = nil
            cleanup()
            throw BridgeError.pinVerificationFailed
        }

        err = AudioOutputUnitStart(unit)
        if err != noErr {
            audioUnit = nil
            bridgeDeviceID = nil
            cleanup()
            throw BridgeError.audioUnitInitFailed(err)
        }
        runningFlag = true
    }

    func stop() {
        runningFlag = false
        if let unit = audioUnit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            audioUnit = nil
        }
        bridgeDeviceID = nil
        ring.clear()
    }

    func drain() { ring.drain() }
    func clear() { ring.clear() }

    @discardableResult
    func pushPCM(_ buffer: AVAudioPCMBuffer, gain: Float, sequence: UInt32? = nil) -> Float {
        let count = Int(buffer.frameLength)
        guard count > 0, let channel = buffer.floatChannelData?[0] else { return 0 }
        return ring.push(UnsafeBufferPointer(start: channel, count: count), gain: gain, sequence: sequence)
    }

    func snapshot(resetWindow: Bool = false) -> VirtualMicRingBuffer.Snapshot {
        ring.snapshot(resetWindow: resetWindow)
    }

    private func isPinnedToBridge() -> Bool {
        guard let unit = audioUnit else { return false }
        var actualID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let err = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &actualID, &size)
        guard err == noErr, actualID != AudioDeviceID(kAudioObjectUnknown) else { return false }
        return actualID == VirtualMicDriverInstaller.findDeviceID(uid: VirtualMicDriverInstaller.bridgeUID)
    }
}

// MARK: - CoreAudio C Callbacks

private func renderCallback(inRefCon: UnsafeMutableRawPointer,
                            ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                            inTimeStamp: UnsafePointer<AudioTimeStamp>,
                            inBusNumber: UInt32,
                            inNumberFrames: UInt32,
                            ioData: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    guard let ioData else { return noErr }
    let bridge = Unmanaged<VirtualMicAudioBridge>.fromOpaque(inRefCon).takeUnretainedValue()
    let abl = UnsafeMutableAudioBufferListPointer(ioData)
    if let first = abl.first, let ptr = first.mData?.assumingMemoryBound(to: Float.self) {
        let n = Int(inNumberFrames)
        bridge.ring.pop(into: ptr, frameCount: n)
        for ch in 1..<abl.count {
            if let chPtr = abl[ch].mData?.assumingMemoryBound(to: Float.self) {
                memcpy(chPtr, ptr, n * MemoryLayout<Float>.size)
            }
        }
    }
    return noErr
}

private func devicesPropertyListener(inObjectID: AudioObjectID,
                                     inNumberAddresses: UInt32,
                                     inAddresses: UnsafePointer<AudioObjectPropertyAddress>,
                                     inClientData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let inClientData else { return noErr }
    let bridge = Unmanaged<VirtualMicAudioBridge>.fromOpaque(inClientData).takeUnretainedValue()
    DispatchQueue.main.async { bridge.handleDevicesChanged() }
    return noErr
}

private func clientRunningPropertyListener(inObjectID: AudioObjectID,
                                           inNumberAddresses: UInt32,
                                           inAddresses: UnsafePointer<AudioObjectPropertyAddress>,
                                           inClientData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let inClientData else { return noErr }
    let bridge = Unmanaged<VirtualMicAudioBridge>.fromOpaque(inClientData).takeUnretainedValue()
    DispatchQueue.main.async { bridge.handleClientRunningPropertyChanged() }
    return noErr
}
