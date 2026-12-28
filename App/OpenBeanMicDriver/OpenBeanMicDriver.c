// SPDX-License-Identifier: Apache-2.0
//
// OpenBeanMicDriver.c — Pure-C CoreAudio AudioServerPlugIn virtual microphone.
//
// Exposes two synchronized 48 kHz mono Float32 devices inside coreaudiod:
//   - Device 2: "OpenBean Microphone"  (dev.openbean.mic.input,  IsHidden=0, input-only)
//   - Device 3: "OpenBean Mic Bridge"  (dev.openbean.mic.bridge, IsHidden=1, output-only)
//
// OpenBean.app writes decoded 48 kHz mono PCM into the hidden bridge device via a pinned
// HALOutput AudioUnit; any macOS app (Doubao Input Method, WeType, Zoom, etc.) selects
// "OpenBean Microphone" as a standard input device. Both devices share a single lock-free
// in-process ring buffer and a monotonic mach_absolute_time clock domain ('OBMC').

#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <string.h>

// MARK: - Constants & Identifiers

#define kPlugInFactoryUUID CFUUIDGetConstantUUIDWithBytes(NULL, \
    0xA9, 0xF3, 0xE7, 0xB1, 0x4C, 0x2D, 0x4E, 0x8A, \
    0x9B, 0x1F, 0x0D, 0x7E, 0x5A, 0x2C, 0x6F, 0x80)

enum {
    kObjectID_PlugIn        = kAudioObjectPlugInObject, // 1
    kObjectID_InputDevice   = 2,
    kObjectID_BridgeDevice  = 3,
    kObjectID_InputStream   = 10,
    kObjectID_InputVolume   = 11,
    kObjectID_InputMute     = 12,
    kObjectID_BridgeStream  = 20,
};

#define kSampleRate             48000.0
#define kChannels               1
#define kClockDomain            0x4F424D43U // 'OBMC'
#define kZeroTimestampPeriod    16384U
#define kRingCapacity           16384U      // power of 2 (~341 ms @ 48 kHz)
#define kRingMask               (kRingCapacity - 1U)
#define kMaxBufferedLag         4096U       // ~85 ms cap inside coreaudiod
#define kBridgeStaleNs          200000000ULL // 200 ms without bridge writes -> silence
#define kMinVolumeDB            (-60.0f)
#define kMaxVolumeDB            0.0f

#define kManufacturerName       CFSTR("OpenBean")
#define kBundleIdentifier       CFSTR("dev.openbean.mic.driver")

#define kInputDeviceName        CFSTR("OpenBean Microphone")
#define kInputDeviceUID         CFSTR("dev.openbean.mic.input")
#define kInputDeviceModelUID    CFSTR("dev.openbean.mic.input.model")
#define kInputStreamName        CFSTR("OpenBean Microphone Input")

#define kBridgeDeviceName       CFSTR("OpenBean Mic Bridge")
#define kBridgeDeviceUID        CFSTR("dev.openbean.mic.bridge")
#define kBridgeDeviceModelUID   CFSTR("dev.openbean.mic.bridge.model")
#define kBridgeStreamName       CFSTR("OpenBean Mic Bridge Output")

// MARK: - Shared Driver State

static pthread_mutex_t          gStateMutex = PTHREAD_MUTEX_INITIALIZER;
static AudioServerPlugInHostRef gPlugInHost = NULL;
static _Atomic UInt32           gPlugInRefCount = 0;

// Shared lock-free SPSC ring buffer inside coreaudiod (zero allocs / zero locks in IO)
static float                    gRing[kRingCapacity];
static _Atomic uint64_t         gWritePos = 0;
static _Atomic uint64_t         gReadPos = 0;
static _Atomic uint64_t         gLastWriteHostTime = 0;

// Input device controls (atomic for lock-free reads in ReadInput)
static _Atomic uint32_t         gInputMute = 0;
static _Atomic float            gInputVolumeScalar = 1.0f;

// Shared clock anchor across both devices
static _Atomic UInt32           gInputIORefCount = 0;
static _Atomic UInt32           gBridgeIORefCount = 0;
static _Atomic UInt32           gInputStreamActive = 1;
static _Atomic UInt32           gBridgeStreamActive = 1;
static mach_timebase_info_data_t gTimebase = { 1, 1 };
static double                   gHostTicksPerFrame = 0.0;
static uint64_t                 gAnchorHostTime = 0;
static uint64_t                 gNumberTimeStamps = 0;

static inline uint64_t HostTicksToNs(uint64_t ticks) {
    if (gTimebase.denom == 0) return ticks;
    return (uint64_t)(((__uint128_t)ticks * gTimebase.numer) / gTimebase.denom);
}

static inline float ScalarToDB(float scalar) {
    if (scalar <= 0.0f) return kMinVolumeDB;
    if (scalar >= 1.0f) return kMaxVolumeDB;
    float db = 20.0f * log10f(scalar);
    if (db < kMinVolumeDB) return kMinVolumeDB;
    if (db > kMaxVolumeDB) return kMaxVolumeDB;
    return db;
}

static inline float DBToScalar(float db) {
    if (db <= kMinVolumeDB) return 0.0f;
    if (db >= kMaxVolumeDB) return 1.0f;
    return powf(10.0f, db / 20.0f);
}

static void ResetClockIfIdleLocked(void) {
    UInt32 total = atomic_load(&gInputIORefCount) + atomic_load(&gBridgeIORefCount);
    if (total == 0) {
        gAnchorHostTime = 0;
        gNumberTimeStamps = 0;
    }
}

static void NotifyPropertyChanged(AudioObjectID objID, AudioObjectPropertySelector selector, AudioObjectPropertyScope scope) {
    AudioServerPlugInHostRef host = NULL;
    pthread_mutex_lock(&gStateMutex);
    host = gPlugInHost;
    pthread_mutex_unlock(&gStateMutex);
    if (host == NULL || host->PropertiesChanged == NULL) return;
    AudioObjectPropertyAddress addr = {
        selector,
        scope,
        kAudioObjectPropertyElementMain
    };
    host->PropertiesChanged(host, objID, 1, &addr);
}

// MARK: - Helper Descriptions

static void FillStreamBasicDescription(AudioStreamBasicDescription* out) {
    out->mSampleRate       = kSampleRate;
    out->mFormatID         = kAudioFormatLinearPCM;
    out->mFormatFlags      = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    out->mBytesPerPacket   = sizeof(float) * kChannels;
    out->mFramesPerPacket  = 1;
    out->mBytesPerFrame    = sizeof(float) * kChannels;
    out->mChannelsPerFrame = kChannels;
    out->mBitsPerChannel   = 32;
    out->mReserved         = 0;
}

static void FillRangedDescription(AudioStreamRangedDescription* out) {
    FillStreamBasicDescription(&out->mFormat);
    out->mSampleRateRange.mMinimum = kSampleRate;
    out->mSampleRateRange.mMaximum = kSampleRate;
}

// MARK: - Forward Declarations

static AudioServerPlugInDriverInterface gDriverInterface;
static AudioServerPlugInDriverInterface* gDriverInterfacePtr = &gDriverInterface;

// MARK: - IUnknown

static HRESULT OpenBeanMic_QueryInterface(void* inDriver, REFIID inUUID, LPVOID* outInterface) {
    (void)inDriver;
    if (outInterface == NULL) return E_POINTER;
    *outInterface = NULL;

    CFUUIDRef requested = CFUUIDCreateFromUUIDBytes(NULL, inUUID);
    if (requested == NULL) return E_NOINTERFACE;

    HRESULT result = E_NOINTERFACE;
    if (CFEqual(requested, IUnknownUUID) || CFEqual(requested, kAudioServerPlugInDriverInterfaceUUID)) {
        atomic_fetch_add(&gPlugInRefCount, 1);
        *outInterface = &gDriverInterfacePtr;
        result = S_OK;
    }
    CFRelease(requested);
    return result;
}

static ULONG OpenBeanMic_AddRef(void* inDriver) {
    (void)inDriver;
    return atomic_fetch_add(&gPlugInRefCount, 1) + 1;
}

static ULONG OpenBeanMic_Release(void* inDriver) {
    (void)inDriver;
    UInt32 prev = atomic_load(&gPlugInRefCount);
    if (prev == 0) return 0;
    return atomic_fetch_sub(&gPlugInRefCount, 1) - 1;
}

// MARK: - Basic PlugIn Operations

static OSStatus OpenBeanMic_Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost) {
    (void)inDriver;
    pthread_mutex_lock(&gStateMutex);
    gPlugInHost = inHost;
    mach_timebase_info(&gTimebase);
    double ticksPerSec = 1e9 * (double)gTimebase.denom / (double)gTimebase.numer;
    gHostTicksPerFrame = ticksPerSec / kSampleRate;
    pthread_mutex_unlock(&gStateMutex);
    return kAudioHardwareNoError;
}

static OSStatus OpenBeanMic_CreateDevice(AudioServerPlugInDriverRef inDriver,
                                         CFDictionaryRef inDescription,
                                         const AudioServerPlugInClientInfo* inClientInfo,
                                         AudioObjectID* outDeviceObjectID) {
    (void)inDriver; (void)inDescription; (void)inClientInfo; (void)outDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus OpenBeanMic_DestroyDevice(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID) {
    (void)inDriver; (void)inDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus OpenBeanMic_AddDeviceClient(AudioServerPlugInDriverRef inDriver,
                                            AudioObjectID inDeviceObjectID,
                                            const AudioServerPlugInClientInfo* inClientInfo) {
    (void)inDriver; (void)inClientInfo;
    if (inDeviceObjectID != kObjectID_InputDevice && inDeviceObjectID != kObjectID_BridgeDevice) {
        return kAudioHardwareBadObjectError;
    }
    return kAudioHardwareNoError;
}

static OSStatus OpenBeanMic_RemoveDeviceClient(AudioServerPlugInDriverRef inDriver,
                                               AudioObjectID inDeviceObjectID,
                                               const AudioServerPlugInClientInfo* inClientInfo) {
    (void)inDriver; (void)inClientInfo;
    if (inDeviceObjectID != kObjectID_InputDevice && inDeviceObjectID != kObjectID_BridgeDevice) {
        return kAudioHardwareBadObjectError;
    }
    return kAudioHardwareNoError;
}

static OSStatus OpenBeanMic_PerformDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver,
                                                             AudioObjectID inDeviceObjectID,
                                                             UInt64 inChangeAction,
                                                             void* inChangeInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return kAudioHardwareNoError;
}

static OSStatus OpenBeanMic_AbortDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver,
                                                           AudioObjectID inDeviceObjectID,
                                                           UInt64 inChangeAction,
                                                           void* inChangeInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return kAudioHardwareNoError;
}

// MARK: - Property Dispatch: HasProperty

static Boolean HasProperty_PlugIn(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyManufacturer:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList:
        case kAudioPlugInPropertyTranslateUIDToDevice:
        case kAudioPlugInPropertyResourceBundle:
            return true;
        default:
            return false;
    }
}

static Boolean HasProperty_Device(AudioObjectID objID, const AudioObjectPropertyAddress* addr) {
    Boolean isInput = (objID == kObjectID_InputDevice);
    AudioObjectPropertyScope streamScope = isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput;

    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioObjectPropertyControlList:
        case kAudioDevicePropertyDeviceUID:
        case kAudioDevicePropertyModelUID:
        case kAudioDevicePropertyTransportType:
        case kAudioDevicePropertyRelatedDevices:
        case kAudioDevicePropertyClockDomain:
        case kAudioDevicePropertyDeviceIsAlive:
        case kAudioDevicePropertyDeviceIsRunning:
        case kAudioDevicePropertyDeviceCanBeDefaultDevice:
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertySafetyOffset:
        case kAudioDevicePropertyStreams:
        case kAudioDevicePropertyNominalSampleRate:
        case kAudioDevicePropertyAvailableNominalSampleRates:
        case kAudioDevicePropertyIsHidden:
        case kAudioDevicePropertyZeroTimeStampPeriod:
        case kAudioDevicePropertyClockIsStable:
            return true;
        case kAudioDevicePropertyPreferredChannelsForStereo:
            return (addr->mScope == streamScope || addr->mScope == kAudioObjectPropertyScopeGlobal);
        case kAudioDevicePropertyIcon:
        case kAudioDevicePropertyPreferredChannelLayout:
            return false;
        default:
            return false;
    }
}

static Boolean HasProperty_Stream(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyName:
        case kAudioStreamPropertyIsActive:
        case kAudioStreamPropertyDirection:
        case kAudioStreamPropertyTerminalType:
        case kAudioStreamPropertyStartingChannel:
        case kAudioStreamPropertyLatency:
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
            return true;
        default:
            return false;
    }
}

static Boolean HasProperty_VolumeControl(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioControlPropertyScope:
        case kAudioControlPropertyElement:
        case kAudioLevelControlPropertyScalarValue:
        case kAudioLevelControlPropertyDecibelValue:
        case kAudioLevelControlPropertyDecibelRange:
        case kAudioLevelControlPropertyConvertScalarToDecibels:
        case kAudioLevelControlPropertyConvertDecibelsToScalar:
            return true;
        default:
            return false;
    }
}

static Boolean HasProperty_MuteControl(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioControlPropertyScope:
        case kAudioControlPropertyElement:
        case kAudioBooleanControlPropertyValue:
            return true;
        default:
            return false;
    }
}

static Boolean OpenBeanMic_HasProperty(AudioServerPlugInDriverRef inDriver,
                                       AudioObjectID inObjectID,
                                       pid_t inClientProcessID,
                                       const AudioObjectPropertyAddress* inAddress) {
    (void)inDriver; (void)inClientProcessID;
    if (inAddress == NULL) return false;
    switch (inObjectID) {
        case kObjectID_PlugIn:       return HasProperty_PlugIn(inAddress);
        case kObjectID_InputDevice:
        case kObjectID_BridgeDevice: return HasProperty_Device(inObjectID, inAddress);
        case kObjectID_InputStream:
        case kObjectID_BridgeStream: return HasProperty_Stream(inAddress);
        case kObjectID_InputVolume:  return HasProperty_VolumeControl(inAddress);
        case kObjectID_InputMute:    return HasProperty_MuteControl(inAddress);
        default:                     return false;
    }
}

// MARK: - Property Dispatch: IsPropertySettable

static OSStatus OpenBeanMic_IsPropertySettable(AudioServerPlugInDriverRef inDriver,
                                               AudioObjectID inObjectID,
                                               pid_t inClientProcessID,
                                               const AudioObjectPropertyAddress* inAddress,
                                               Boolean* outIsSettable) {
    (void)inDriver; (void)inClientProcessID;
    if (inAddress == NULL || outIsSettable == NULL) return kAudioHardwareIllegalOperationError;
    *outIsSettable = false;

    switch (inObjectID) {
        case kObjectID_InputStream:
        case kObjectID_BridgeStream:
            if (inAddress->mSelector == kAudioStreamPropertyIsActive) {
                *outIsSettable = true;
            } else if (inAddress->mSelector == kAudioStreamPropertyVirtualFormat ||
                       inAddress->mSelector == kAudioStreamPropertyPhysicalFormat) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        case kObjectID_InputDevice:
        case kObjectID_BridgeDevice:
            if (inAddress->mSelector == kAudioDevicePropertyNominalSampleRate) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        case kObjectID_InputVolume:
            if (inAddress->mSelector == kAudioLevelControlPropertyScalarValue ||
                inAddress->mSelector == kAudioLevelControlPropertyDecibelValue) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        case kObjectID_InputMute:
            if (inAddress->mSelector == kAudioBooleanControlPropertyValue) {
                *outIsSettable = true;
            }
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareNoError;
    }
}

// MARK: - Property Dispatch: GetPropertyDataSize

static OSStatus OpenBeanMic_GetPropertyDataSize(AudioServerPlugInDriverRef inDriver,
                                                AudioObjectID inObjectID,
                                                pid_t inClientProcessID,
                                                const AudioObjectPropertyAddress* inAddress,
                                                UInt32 inQualifierDataSize,
                                                const void* inQualifierData,
                                                UInt32* outDataSize) {
    (void)inDriver; (void)inClientProcessID; (void)inQualifierDataSize; (void)inQualifierData;
    if (inAddress == NULL || outDataSize == NULL) return kAudioHardwareIllegalOperationError;
    *outDataSize = 0;

    if (inObjectID == kObjectID_PlugIn) {
        switch (inAddress->mSelector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyManufacturer:
            case kAudioPlugInPropertyResourceBundle:
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwnedObjects:
            case kAudioPlugInPropertyDeviceList:
                *outDataSize = 2 * sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            case kAudioPlugInPropertyTranslateUIDToDevice:
                *outDataSize = sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    if (inObjectID == kObjectID_InputDevice || inObjectID == kObjectID_BridgeDevice) {
        Boolean isInput = (inObjectID == kObjectID_InputDevice);
        AudioObjectPropertyScope dirScope = isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput;
        switch (inAddress->mSelector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyName:
            case kAudioObjectPropertyManufacturer:
            case kAudioDevicePropertyDeviceUID:
            case kAudioDevicePropertyModelUID:
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwnedObjects:
                if (isInput) {
                    if (inAddress->mScope == kAudioObjectPropertyScopeGlobal) *outDataSize = 3 * sizeof(AudioObjectID);
                    else if (inAddress->mScope == kAudioObjectPropertyScopeInput) *outDataSize = 3 * sizeof(AudioObjectID);
                    else *outDataSize = 0;
                } else {
                    if (inAddress->mScope == kAudioObjectPropertyScopeGlobal || inAddress->mScope == kAudioObjectPropertyScopeOutput) {
                        *outDataSize = sizeof(AudioObjectID);
                    } else {
                        *outDataSize = 0;
                    }
                }
                return kAudioHardwareNoError;
            case kAudioObjectPropertyControlList:
                *outDataSize = isInput ? (2 * sizeof(AudioObjectID)) : 0;
                return kAudioHardwareNoError;
            case kAudioDevicePropertyTransportType:
            case kAudioDevicePropertyClockDomain:
            case kAudioDevicePropertyDeviceIsAlive:
            case kAudioDevicePropertyDeviceIsRunning:
            case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
            case kAudioDevicePropertyLatency:
            case kAudioDevicePropertySafetyOffset:
            case kAudioDevicePropertyIsHidden:
            case kAudioDevicePropertyZeroTimeStampPeriod:
            case kAudioDevicePropertyClockIsStable:
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyRelatedDevices:
                *outDataSize = sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyStreams:
                if (inAddress->mScope == kAudioObjectPropertyScopeGlobal || inAddress->mScope == dirScope) {
                    *outDataSize = sizeof(AudioObjectID);
                } else {
                    *outDataSize = 0;
                }
                return kAudioHardwareNoError;
            case kAudioDevicePropertyNominalSampleRate:
                *outDataSize = sizeof(Float64);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyAvailableNominalSampleRates:
                *outDataSize = sizeof(AudioValueRange);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyPreferredChannelsForStereo:
                *outDataSize = 2 * sizeof(UInt32);
                return kAudioHardwareNoError;
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    if (inObjectID == kObjectID_InputStream || inObjectID == kObjectID_BridgeStream) {
        switch (inAddress->mSelector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyName:
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            case kAudioStreamPropertyIsActive:
            case kAudioStreamPropertyDirection:
            case kAudioStreamPropertyTerminalType:
            case kAudioStreamPropertyStartingChannel:
            case kAudioStreamPropertyLatency:
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat:
                *outDataSize = sizeof(AudioStreamBasicDescription);
                return kAudioHardwareNoError;
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats:
                *outDataSize = sizeof(AudioStreamRangedDescription);
                return kAudioHardwareNoError;
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    if (inObjectID == kObjectID_InputVolume) {
        switch (inAddress->mSelector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioControlPropertyScope:
            case kAudioControlPropertyElement:
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwnedObjects:
                *outDataSize = 0;
                return kAudioHardwareNoError;
            case kAudioLevelControlPropertyScalarValue:
            case kAudioLevelControlPropertyDecibelValue:
            case kAudioLevelControlPropertyConvertScalarToDecibels:
            case kAudioLevelControlPropertyConvertDecibelsToScalar:
                *outDataSize = sizeof(Float32);
                return kAudioHardwareNoError;
            case kAudioLevelControlPropertyDecibelRange:
                *outDataSize = sizeof(AudioValueRange);
                return kAudioHardwareNoError;
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    if (inObjectID == kObjectID_InputMute) {
        switch (inAddress->mSelector) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioControlPropertyScope:
            case kAudioControlPropertyElement:
            case kAudioBooleanControlPropertyValue:
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwnedObjects:
                *outDataSize = 0;
                return kAudioHardwareNoError;
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    return kAudioHardwareBadObjectError;
}

// MARK: - Property Dispatch: GetPropertyData

static OSStatus OpenBeanMic_GetPropertyData(AudioServerPlugInDriverRef inDriver,
                                            AudioObjectID inObjectID,
                                            pid_t inClientProcessID,
                                            const AudioObjectPropertyAddress* inAddress,
                                            UInt32 inQualifierDataSize,
                                            const void* inQualifierData,
                                            UInt32 inDataSize,
                                            UInt32* outDataSize,
                                            void* outData) {
    (void)inDriver; (void)inClientProcessID;
    if (inAddress == NULL || outDataSize == NULL || outData == NULL) {
        return kAudioHardwareIllegalOperationError;
    }

    if (inObjectID == kObjectID_PlugIn) {
        switch (inAddress->mSelector) {
            case kAudioObjectPropertyBaseClass:
                if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                *(AudioClassID*)outData = kAudioObjectClassID;
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyClass:
                if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                *(AudioClassID*)outData = kAudioPlugInClassID;
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwner:
                if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectID*)outData = kAudioObjectUnknown;
                *outDataSize = sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyManufacturer:
                if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                *(CFStringRef*)outData = kManufacturerName;
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            case kAudioPlugInPropertyResourceBundle:
                if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                *(CFStringRef*)outData = CFSTR("");
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwnedObjects:
            case kAudioPlugInPropertyDeviceList: {
                UInt32 count = inDataSize / sizeof(AudioObjectID);
                if (count > 2) count = 2;
                AudioObjectID* list = (AudioObjectID*)outData;
                if (count >= 1) list[0] = kObjectID_InputDevice;
                if (count >= 2) list[1] = kObjectID_BridgeDevice;
                *outDataSize = count * sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            }
            case kAudioPlugInPropertyTranslateUIDToDevice: {
                if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                if (inQualifierDataSize < sizeof(CFStringRef) || inQualifierData == NULL) {
                    return kAudioHardwareBadPropertySizeError;
                }
                CFStringRef uid = *(const CFStringRef*)inQualifierData;
                if (uid != NULL && CFEqual(uid, kInputDeviceUID)) {
                    *(AudioObjectID*)outData = kObjectID_InputDevice;
                } else if (uid != NULL && CFEqual(uid, kBridgeDeviceUID)) {
                    *(AudioObjectID*)outData = kObjectID_BridgeDevice;
                } else {
                    *(AudioObjectID*)outData = kAudioObjectUnknown;
                }
                *outDataSize = sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            }
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    if (inObjectID == kObjectID_InputDevice || inObjectID == kObjectID_BridgeDevice) {
        Boolean isInput = (inObjectID == kObjectID_InputDevice);
        AudioObjectPropertyScope dirScope = isInput ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput;
        switch (inAddress->mSelector) {
            case kAudioObjectPropertyBaseClass:
                if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                *(AudioClassID*)outData = kAudioObjectClassID;
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyClass:
                if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                *(AudioClassID*)outData = kAudioDeviceClassID;
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwner:
                if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectID*)outData = kObjectID_PlugIn;
                *outDataSize = sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyName:
                if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                *(CFStringRef*)outData = isInput ? kInputDeviceName : kBridgeDeviceName;
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyManufacturer:
                if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                *(CFStringRef*)outData = kManufacturerName;
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyDeviceUID:
                if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                *(CFStringRef*)outData = isInput ? kInputDeviceUID : kBridgeDeviceUID;
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyModelUID:
                if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                *(CFStringRef*)outData = isInput ? kInputDeviceModelUID : kBridgeDeviceModelUID;
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwnedObjects: {
                AudioObjectID* list = (AudioObjectID*)outData;
                if (isInput) {
                    if (inAddress->mScope == kAudioObjectPropertyScopeGlobal || inAddress->mScope == kAudioObjectPropertyScopeInput) {
                        UInt32 count = inDataSize / sizeof(AudioObjectID);
                        if (count > 3) count = 3;
                        if (count >= 1) list[0] = kObjectID_InputStream;
                        if (count >= 2) list[1] = kObjectID_InputVolume;
                        if (count >= 3) list[2] = kObjectID_InputMute;
                        *outDataSize = count * sizeof(AudioObjectID);
                    } else {
                        *outDataSize = 0;
                    }
                } else {
                    if (inAddress->mScope == kAudioObjectPropertyScopeGlobal || inAddress->mScope == kAudioObjectPropertyScopeOutput) {
                        UInt32 count = inDataSize / sizeof(AudioObjectID);
                        if (count >= 1) {
                            list[0] = kObjectID_BridgeStream;
                            *outDataSize = sizeof(AudioObjectID);
                        } else {
                            *outDataSize = 0;
                        }
                    } else {
                        *outDataSize = 0;
                    }
                }
                return kAudioHardwareNoError;
            }
            case kAudioObjectPropertyControlList: {
                if (!isInput) { *outDataSize = 0; return kAudioHardwareNoError; }
                AudioObjectID* list = (AudioObjectID*)outData;
                UInt32 count = inDataSize / sizeof(AudioObjectID);
                if (count > 2) count = 2;
                if (count >= 1) list[0] = kObjectID_InputVolume;
                if (count >= 2) list[1] = kObjectID_InputMute;
                *outDataSize = count * sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            }
            case kAudioDevicePropertyTransportType:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = kAudioDeviceTransportTypeVirtual;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyRelatedDevices:
                if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectID*)outData = inObjectID;
                *outDataSize = sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyClockDomain:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = kClockDomain;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyDeviceIsAlive:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = 1;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyDeviceIsRunning:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = (atomic_load(isInput ? &gInputIORefCount : &gBridgeIORefCount) > 0) ? 1 : 0;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyDeviceCanBeDefaultDevice:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = (isInput && (inAddress->mScope == kAudioObjectPropertyScopeInput)) ? 1 : 0;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = 0;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyLatency:
            case kAudioDevicePropertySafetyOffset:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = 0;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyStreams:
                if (inAddress->mScope == kAudioObjectPropertyScopeGlobal || inAddress->mScope == dirScope) {
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *(AudioObjectID*)outData = isInput ? kObjectID_InputStream : kObjectID_BridgeStream;
                    *outDataSize = sizeof(AudioObjectID);
                } else {
                    *outDataSize = 0;
                }
                return kAudioHardwareNoError;
            case kAudioDevicePropertyNominalSampleRate:
                if (inDataSize < sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
                *(Float64*)outData = kSampleRate;
                *outDataSize = sizeof(Float64);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyAvailableNominalSampleRates:
                if (inDataSize < sizeof(AudioValueRange)) return kAudioHardwareBadPropertySizeError;
                ((AudioValueRange*)outData)->mMinimum = kSampleRate;
                ((AudioValueRange*)outData)->mMaximum = kSampleRate;
                *outDataSize = sizeof(AudioValueRange);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyIsHidden:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = isInput ? 0 : 1;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyPreferredChannelsForStereo: {
                if (inDataSize < 2 * sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                UInt32* ch = (UInt32*)outData;
                ch[0] = 1;
                ch[1] = 1;
                *outDataSize = 2 * sizeof(UInt32);
                return kAudioHardwareNoError;
            }
            case kAudioDevicePropertyZeroTimeStampPeriod:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = kZeroTimestampPeriod;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioDevicePropertyClockIsStable:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = 1;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    if (inObjectID == kObjectID_InputStream || inObjectID == kObjectID_BridgeStream) {
        Boolean isInput = (inObjectID == kObjectID_InputStream);
        switch (inAddress->mSelector) {
            case kAudioObjectPropertyBaseClass:
                if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                *(AudioClassID*)outData = kAudioObjectClassID;
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyClass:
                if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                *(AudioClassID*)outData = kAudioStreamClassID;
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwner:
                if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectID*)outData = isInput ? kObjectID_InputDevice : kObjectID_BridgeDevice;
                *outDataSize = sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyName:
                if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                *(CFStringRef*)outData = isInput ? kInputStreamName : kBridgeStreamName;
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            case kAudioStreamPropertyIsActive:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = atomic_load(isInput ? &gInputStreamActive : &gBridgeStreamActive);
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioStreamPropertyDirection:
                // 1 = input, 0 = output
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = isInput ? 1 : 0;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioStreamPropertyTerminalType:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = isInput ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeLine;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioStreamPropertyStartingChannel:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = 1;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioStreamPropertyLatency:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = 0;
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat:
                if (inDataSize < sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
                FillStreamBasicDescription((AudioStreamBasicDescription*)outData);
                *outDataSize = sizeof(AudioStreamBasicDescription);
                return kAudioHardwareNoError;
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats:
                if (inDataSize < sizeof(AudioStreamRangedDescription)) return kAudioHardwareBadPropertySizeError;
                FillRangedDescription((AudioStreamRangedDescription*)outData);
                *outDataSize = sizeof(AudioStreamRangedDescription);
                return kAudioHardwareNoError;
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    if (inObjectID == kObjectID_InputVolume) {
        switch (inAddress->mSelector) {
            case kAudioObjectPropertyBaseClass:
                if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                *(AudioClassID*)outData = kAudioLevelControlClassID;
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyClass:
                if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                *(AudioClassID*)outData = kAudioVolumeControlClassID;
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwner:
                if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectID*)outData = kObjectID_InputDevice;
                *outDataSize = sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwnedObjects:
                *outDataSize = 0;
                return kAudioHardwareNoError;
            case kAudioControlPropertyScope:
                if (inDataSize < sizeof(AudioObjectPropertyScope)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectPropertyScope*)outData = kAudioObjectPropertyScopeInput;
                *outDataSize = sizeof(AudioObjectPropertyScope);
                return kAudioHardwareNoError;
            case kAudioControlPropertyElement:
                if (inDataSize < sizeof(AudioObjectPropertyElement)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectPropertyElement*)outData = kAudioObjectPropertyElementMain;
                *outDataSize = sizeof(AudioObjectPropertyElement);
                return kAudioHardwareNoError;
            case kAudioLevelControlPropertyScalarValue:
                if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                *(Float32*)outData = atomic_load(&gInputVolumeScalar);
                *outDataSize = sizeof(Float32);
                return kAudioHardwareNoError;
            case kAudioLevelControlPropertyDecibelValue:
                if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                *(Float32*)outData = ScalarToDB(atomic_load(&gInputVolumeScalar));
                *outDataSize = sizeof(Float32);
                return kAudioHardwareNoError;
            case kAudioLevelControlPropertyDecibelRange:
                if (inDataSize < sizeof(AudioValueRange)) return kAudioHardwareBadPropertySizeError;
                ((AudioValueRange*)outData)->mMinimum = kMinVolumeDB;
                ((AudioValueRange*)outData)->mMaximum = kMaxVolumeDB;
                *outDataSize = sizeof(AudioValueRange);
                return kAudioHardwareNoError;
            case kAudioLevelControlPropertyConvertScalarToDecibels: {
                if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                Float32 val = *(Float32*)outData;
                *(Float32*)outData = ScalarToDB(val);
                *outDataSize = sizeof(Float32);
                return kAudioHardwareNoError;
            }
            case kAudioLevelControlPropertyConvertDecibelsToScalar: {
                if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                Float32 val = *(Float32*)outData;
                *(Float32*)outData = DBToScalar(val);
                *outDataSize = sizeof(Float32);
                return kAudioHardwareNoError;
            }
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    if (inObjectID == kObjectID_InputMute) {
        switch (inAddress->mSelector) {
            case kAudioObjectPropertyBaseClass:
                if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                *(AudioClassID*)outData = kAudioBooleanControlClassID;
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyClass:
                if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                *(AudioClassID*)outData = kAudioMuteControlClassID;
                *outDataSize = sizeof(AudioClassID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwner:
                if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectID*)outData = kObjectID_InputDevice;
                *outDataSize = sizeof(AudioObjectID);
                return kAudioHardwareNoError;
            case kAudioObjectPropertyOwnedObjects:
                *outDataSize = 0;
                return kAudioHardwareNoError;
            case kAudioControlPropertyScope:
                if (inDataSize < sizeof(AudioObjectPropertyScope)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectPropertyScope*)outData = kAudioObjectPropertyScopeInput;
                *outDataSize = sizeof(AudioObjectPropertyScope);
                return kAudioHardwareNoError;
            case kAudioControlPropertyElement:
                if (inDataSize < sizeof(AudioObjectPropertyElement)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectPropertyElement*)outData = kAudioObjectPropertyElementMain;
                *outDataSize = sizeof(AudioObjectPropertyElement);
                return kAudioHardwareNoError;
            case kAudioBooleanControlPropertyValue:
                if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                *(UInt32*)outData = atomic_load(&gInputMute);
                *outDataSize = sizeof(UInt32);
                return kAudioHardwareNoError;
            default:
                return kAudioHardwareUnknownPropertyError;
        }
    }

    return kAudioHardwareBadObjectError;
}

// MARK: - Property Dispatch: SetPropertyData

static OSStatus OpenBeanMic_SetPropertyData(AudioServerPlugInDriverRef inDriver,
                                            AudioObjectID inObjectID,
                                            pid_t inClientProcessID,
                                            const AudioObjectPropertyAddress* inAddress,
                                            UInt32 inQualifierDataSize,
                                            const void* inQualifierData,
                                            UInt32 inDataSize,
                                            const void* inData) {
    (void)inDriver; (void)inClientProcessID; (void)inQualifierDataSize; (void)inQualifierData;
    if (inAddress == NULL || inData == NULL) return kAudioHardwareIllegalOperationError;

    if (inObjectID == kObjectID_InputStream || inObjectID == kObjectID_BridgeStream) {
        Boolean isInput = (inObjectID == kObjectID_InputStream);
        if (inAddress->mSelector == kAudioStreamPropertyIsActive) {
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            UInt32 active = (*(const UInt32*)inData) ? 1 : 0;
            atomic_store(isInput ? &gInputStreamActive : &gBridgeStreamActive, active);
            NotifyPropertyChanged(inObjectID, kAudioStreamPropertyIsActive, kAudioObjectPropertyScopeGlobal);
            return kAudioHardwareNoError;
        }
        if (inAddress->mSelector == kAudioStreamPropertyVirtualFormat ||
            inAddress->mSelector == kAudioStreamPropertyPhysicalFormat) {
            if (inDataSize < sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
            const AudioStreamBasicDescription* fmt = (const AudioStreamBasicDescription*)inData;
            if (fabs(fmt->mSampleRate - kSampleRate) > 0.5 || fmt->mChannelsPerFrame != kChannels) {
                return kAudioDeviceUnsupportedFormatError;
            }
            return kAudioHardwareNoError;
        }
        return kAudioHardwareUnsupportedOperationError;
    }

    if (inObjectID == kObjectID_InputDevice || inObjectID == kObjectID_BridgeDevice) {
        if (inAddress->mSelector == kAudioDevicePropertyNominalSampleRate) {
            if (inDataSize < sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
            Float64 rate = *(const Float64*)inData;
            if (fabs(rate - kSampleRate) > 0.5) return kAudioDeviceUnsupportedFormatError;
            return kAudioHardwareNoError;
        }
        return kAudioHardwareUnsupportedOperationError;
    }

    if (inObjectID == kObjectID_InputVolume) {
        if (inAddress->mSelector == kAudioLevelControlPropertyScalarValue) {
            if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
            float s = *(const Float32*)inData;
            if (s < 0.0f) s = 0.0f;
            if (s > 1.0f) s = 1.0f;
            atomic_store(&gInputVolumeScalar, s);
            NotifyPropertyChanged(kObjectID_InputVolume, kAudioLevelControlPropertyScalarValue, kAudioObjectPropertyScopeGlobal);
            NotifyPropertyChanged(kObjectID_InputVolume, kAudioLevelControlPropertyDecibelValue, kAudioObjectPropertyScopeGlobal);
            return kAudioHardwareNoError;
        }
        if (inAddress->mSelector == kAudioLevelControlPropertyDecibelValue) {
            if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
            float db = *(const Float32*)inData;
            atomic_store(&gInputVolumeScalar, DBToScalar(db));
            NotifyPropertyChanged(kObjectID_InputVolume, kAudioLevelControlPropertyScalarValue, kAudioObjectPropertyScopeGlobal);
            NotifyPropertyChanged(kObjectID_InputVolume, kAudioLevelControlPropertyDecibelValue, kAudioObjectPropertyScopeGlobal);
            return kAudioHardwareNoError;
        }
        return kAudioHardwareUnsupportedOperationError;
    }

    if (inObjectID == kObjectID_InputMute) {
        if (inAddress->mSelector == kAudioBooleanControlPropertyValue) {
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            UInt32 mute = (*(const UInt32*)inData) ? 1 : 0;
            atomic_store(&gInputMute, mute);
            NotifyPropertyChanged(kObjectID_InputMute, kAudioBooleanControlPropertyValue, kAudioObjectPropertyScopeGlobal);
            return kAudioHardwareNoError;
        }
        return kAudioHardwareUnsupportedOperationError;
    }

    return kAudioHardwareUnsupportedOperationError;
}

// MARK: - IO Operations (Real-Time Safe)

static OSStatus OpenBeanMic_StartIO(AudioServerPlugInDriverRef inDriver,
                                    AudioObjectID inDeviceObjectID,
                                    UInt32 inClientID) {
    (void)inDriver; (void)inClientID;
    if (inDeviceObjectID != kObjectID_InputDevice && inDeviceObjectID != kObjectID_BridgeDevice) {
        return kAudioHardwareBadObjectError;
    }

    pthread_mutex_lock(&gStateMutex);
    UInt32 totalBefore = atomic_load(&gInputIORefCount) + atomic_load(&gBridgeIORefCount);
    if (inDeviceObjectID == kObjectID_InputDevice) {
        atomic_fetch_add(&gInputIORefCount, 1);
    } else {
        atomic_fetch_add(&gBridgeIORefCount, 1);
    }
    if (totalBefore == 0) {
        gAnchorHostTime = mach_absolute_time();
        gNumberTimeStamps = 0;
    }
    pthread_mutex_unlock(&gStateMutex);
    return kAudioHardwareNoError;
}

static OSStatus OpenBeanMic_StopIO(AudioServerPlugInDriverRef inDriver,
                                   AudioObjectID inDeviceObjectID,
                                   UInt32 inClientID) {
    (void)inDriver; (void)inClientID;
    if (inDeviceObjectID != kObjectID_InputDevice && inDeviceObjectID != kObjectID_BridgeDevice) {
        return kAudioHardwareBadObjectError;
    }

    pthread_mutex_lock(&gStateMutex);
    if (inDeviceObjectID == kObjectID_InputDevice) {
        if (atomic_load(&gInputIORefCount) > 0) atomic_fetch_sub(&gInputIORefCount, 1);
    } else {
        if (atomic_load(&gBridgeIORefCount) > 0) atomic_fetch_sub(&gBridgeIORefCount, 1);
        if (atomic_load(&gBridgeIORefCount) == 0) {
            atomic_store(&gLastWriteHostTime, 0);
        }
    }
    ResetClockIfIdleLocked();
    pthread_mutex_unlock(&gStateMutex);
    return kAudioHardwareNoError;
}

static OSStatus OpenBeanMic_GetZeroTimeStamp(AudioServerPlugInDriverRef inDriver,
                                             AudioObjectID inDeviceObjectID,
                                             UInt32 inClientID,
                                             Float64* outSampleTime,
                                             UInt64* outHostTime,
                                             UInt64* outSeed) {
    (void)inDriver; (void)inClientID;
    if (inDeviceObjectID != kObjectID_InputDevice && inDeviceObjectID != kObjectID_BridgeDevice) {
        return kAudioHardwareBadObjectError;
    }
    if (outSampleTime == NULL || outHostTime == NULL || outSeed == NULL) {
        return kAudioHardwareIllegalOperationError;
    }

    uint64_t now = mach_absolute_time();
    uint64_t anchor = gAnchorHostTime;
    double ticksPerFrame = gHostTicksPerFrame;
    if (anchor == 0 || ticksPerFrame <= 0.0) {
        *outSampleTime = 0.0;
        *outHostTime = now;
        *outSeed = 1;
        return kAudioHardwareNoError;
    }

    double ticksPerCycle = ticksPerFrame * (double)kZeroTimestampPeriod;
    uint64_t currentCycle = 0;
    if (now > anchor) {
        currentCycle = (uint64_t)((double)(now - anchor) / ticksPerCycle);
    }
    uint64_t cycleHostTime = anchor + (uint64_t)((double)currentCycle * ticksPerCycle);

    if (currentCycle != gNumberTimeStamps) {
        gNumberTimeStamps = currentCycle;
    }

    *outSampleTime = (Float64)(currentCycle * (uint64_t)kZeroTimestampPeriod);
    *outHostTime   = cycleHostTime;
    *outSeed       = 1;
    return kAudioHardwareNoError;
}

static OSStatus OpenBeanMic_WillDoIOOperation(AudioServerPlugInDriverRef inDriver,
                                              AudioObjectID inDeviceObjectID,
                                              UInt32 inClientID,
                                              UInt32 inOperationID,
                                              Boolean* outWillDo,
                                              Boolean* outWillDoInPlace) {
    (void)inDriver; (void)inClientID;
    if (outWillDo == NULL || outWillDoInPlace == NULL) return kAudioHardwareIllegalOperationError;
    *outWillDo = false;
    *outWillDoInPlace = true;

    if (inDeviceObjectID == kObjectID_InputDevice) {
        if (inOperationID == kAudioServerPlugInIOOperationReadInput) {
            *outWillDo = true;
            *outWillDoInPlace = true;
        }
        return kAudioHardwareNoError;
    }
    if (inDeviceObjectID == kObjectID_BridgeDevice) {
        if (inOperationID == kAudioServerPlugInIOOperationWriteMix) {
            *outWillDo = true;
            *outWillDoInPlace = true;
        }
        return kAudioHardwareNoError;
    }
    return kAudioHardwareBadObjectError;
}

static OSStatus OpenBeanMic_BeginIOOperation(AudioServerPlugInDriverRef inDriver,
                                             AudioObjectID inDeviceObjectID,
                                             UInt32 inClientID,
                                             UInt32 inOperationID,
                                             UInt32 inIOBufferFrameSize,
                                             const AudioServerPlugInIOCycleInfo* inIOCycleInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID;
    (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return kAudioHardwareNoError;
}

static OSStatus OpenBeanMic_DoIOOperation(AudioServerPlugInDriverRef inDriver,
                                          AudioObjectID inDeviceObjectID,
                                          AudioObjectID inStreamObjectID,
                                          UInt32 inClientID,
                                          UInt32 inOperationID,
                                          UInt32 inIOBufferFrameSize,
                                          const AudioServerPlugInIOCycleInfo* inIOCycleInfo,
                                          void* ioMainBuffer,
                                          void* ioSecondaryBuffer) {
    (void)inDriver; (void)inStreamObjectID; (void)inClientID;
    (void)inIOCycleInfo; (void)ioSecondaryBuffer;

    if (ioMainBuffer == NULL || inIOBufferFrameSize == 0) return kAudioHardwareNoError;
    float* buf = (float*)ioMainBuffer;

    // Hidden bridge device output -> write into shared ring buffer
    if (inDeviceObjectID == kObjectID_BridgeDevice &&
        inOperationID == kAudioServerPlugInIOOperationWriteMix) {
        uint64_t w = atomic_load_explicit(&gWritePos, memory_order_relaxed);
        for (UInt32 i = 0; i < inIOBufferFrameSize; ++i) {
            gRing[(w + i) & kRingMask] = buf[i];
        }
        uint64_t newW = w + inIOBufferFrameSize;
        atomic_store_explicit(&gWritePos, newW, memory_order_release);
        atomic_store_explicit(&gLastWriteHostTime, mach_absolute_time(), memory_order_release);

        // Keep latency tight if the input reader falls far behind
        uint64_t r = atomic_load_explicit(&gReadPos, memory_order_acquire);
        if (newW > r && (newW - r) > kMaxBufferedLag) {
            atomic_store_explicit(&gReadPos, newW - kMaxBufferedLag, memory_order_release);
        }
        return kAudioHardwareNoError;
    }

    // Visible microphone input -> read from shared ring buffer
    if (inDeviceObjectID == kObjectID_InputDevice &&
        inOperationID == kAudioServerPlugInIOOperationReadInput) {
        uint32_t muted = atomic_load_explicit(&gInputMute, memory_order_relaxed);
        uint64_t lastWrite = atomic_load_explicit(&gLastWriteHostTime, memory_order_acquire);
        uint64_t now = mach_absolute_time();

        if (muted || lastWrite == 0 || (now > lastWrite && HostTicksToNs(now - lastWrite) > kBridgeStaleNs)) {
            memset(buf, 0, inIOBufferFrameSize * sizeof(float));
            return kAudioHardwareNoError;
        }

        uint64_t w = atomic_load_explicit(&gWritePos, memory_order_acquire);
        uint64_t r = atomic_load_explicit(&gReadPos, memory_order_relaxed);
        uint64_t avail = (w > r) ? (w - r) : 0;
        if (avail > kRingCapacity) {
            r = w - kRingCapacity;
            avail = kRingCapacity;
        }

        UInt32 toCopy = (avail < inIOBufferFrameSize) ? (UInt32)avail : inIOBufferFrameSize;
        float gain = atomic_load_explicit(&gInputVolumeScalar, memory_order_relaxed);

        for (UInt32 i = 0; i < toCopy; ++i) {
            buf[i] = gRing[(r + i) & kRingMask] * gain;
        }
        if (toCopy < inIOBufferFrameSize) {
            memset(buf + toCopy, 0, (inIOBufferFrameSize - toCopy) * sizeof(float));
        }
        atomic_store_explicit(&gReadPos, r + toCopy, memory_order_release);
        return kAudioHardwareNoError;
    }

    return kAudioHardwareNoError;
}

static OSStatus OpenBeanMic_EndIOOperation(AudioServerPlugInDriverRef inDriver,
                                           AudioObjectID inDeviceObjectID,
                                           UInt32 inClientID,
                                           UInt32 inOperationID,
                                           UInt32 inIOBufferFrameSize,
                                           const AudioServerPlugInIOCycleInfo* inIOCycleInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID;
    (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return kAudioHardwareNoError;
}

// MARK: - Interface VTable & Factory Entry Point

static AudioServerPlugInDriverInterface gDriverInterface = {
    ._reserved                         = NULL,
    .QueryInterface                    = OpenBeanMic_QueryInterface,
    .AddRef                            = OpenBeanMic_AddRef,
    .Release                           = OpenBeanMic_Release,
    .Initialize                        = OpenBeanMic_Initialize,
    .CreateDevice                      = OpenBeanMic_CreateDevice,
    .DestroyDevice                     = OpenBeanMic_DestroyDevice,
    .AddDeviceClient                   = OpenBeanMic_AddDeviceClient,
    .RemoveDeviceClient                = OpenBeanMic_RemoveDeviceClient,
    .PerformDeviceConfigurationChange  = OpenBeanMic_PerformDeviceConfigurationChange,
    .AbortDeviceConfigurationChange    = OpenBeanMic_AbortDeviceConfigurationChange,
    .HasProperty                       = OpenBeanMic_HasProperty,
    .IsPropertySettable                = OpenBeanMic_IsPropertySettable,
    .GetPropertyDataSize               = OpenBeanMic_GetPropertyDataSize,
    .GetPropertyData                   = OpenBeanMic_GetPropertyData,
    .SetPropertyData                   = OpenBeanMic_SetPropertyData,
    .StartIO                           = OpenBeanMic_StartIO,
    .StopIO                            = OpenBeanMic_StopIO,
    .GetZeroTimeStamp                  = OpenBeanMic_GetZeroTimeStamp,
    .WillDoIOOperation                 = OpenBeanMic_WillDoIOOperation,
    .BeginIOOperation                  = OpenBeanMic_BeginIOOperation,
    .DoIOOperation                     = OpenBeanMic_DoIOOperation,
    .EndIOOperation                    = OpenBeanMic_EndIOOperation,
};

__attribute__((visibility("default")))
void* OpenBeanMicDriverCreate(CFAllocatorRef inAllocator, CFUUIDRef inRequestedTypeUUID) {
    (void)inAllocator;
    if (inRequestedTypeUUID == NULL || !CFEqual(inRequestedTypeUUID, kAudioServerPlugInTypeUUID)) {
        return NULL;
    }
    atomic_fetch_add(&gPlugInRefCount, 1);
    return &gDriverInterfacePtr;
}
