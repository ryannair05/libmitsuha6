#ifndef MSHF_PROTOCOL_H
#define MSHF_PROTOCOL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <float.h>
#include <dispatch/dispatch.h>
#include <assert.h>

#define MSHF_PROTOCOL_PORT 44333
#define MSHF_PROTOCOL_HEADER_SIZE 32
#define MSHF_PROTOCOL_MAX_PACKET_SIZE 1024
#define MSHF_PROTOCOL_FEATURE_PREFIX_SIZE 28
#define MSHF_PROTOCOL_MAX_FEATURE_VALUES 64
#define MSHF_PROTOCOL_SUBSCRIBE_PAYLOAD_SIZE 8
/// While nothing is audible, a frame that says so comes this often. A client that
/// gets none for clearly longer has lost the server.
#define MSHF_PROTOCOL_SILENCE_INTERVAL_NS UINT64_C(2000000000)

static_assert(MSHF_PROTOCOL_HEADER_SIZE ==
                  4 + sizeof(uint16_t) + sizeof(uint16_t) +
                      3 * sizeof(uint64_t),
              "MSH2 header size must match its encoded fields");
static_assert(MSHF_PROTOCOL_FEATURE_PREFIX_SIZE +
                      2 * MSHF_PROTOCOL_MAX_FEATURE_VALUES * sizeof(float) <=
                  MSHF_PROTOCOL_MAX_PACKET_SIZE - MSHF_PROTOCOL_HEADER_SIZE,
              "Combined feature payload must fit in one MSH2 packet");
static_assert(sizeof(float) == 4 && FLT_RADIX == 2 && FLT_MANT_DIG == 24 &&
                  FLT_MAX_EXP == 128,
              "MSH2 requires four-byte IEEE-style float values");

enum MSHFMessageType {
    MSHFMessageTypeSubscribe = 1,
    MSHFMessageTypeUnsubscribe = 2,
    MSHFMessageTypeFeature = 3,
};

enum MSHFFeatureMask {
    MSHFFeatureMaskWaveform = 1u << 0,
    MSHFFeatureMaskSpectrum = 1u << 1,
    MSHFFeatureMaskAll = MSHFFeatureMaskWaveform | MSHFFeatureMaskSpectrum,
};

enum MSHFFeatureStatus {
    MSHFFeatureStatusSilence = 1u << 0,
    MSHFFeatureStatusClipping = 1u << 1,
    MSHFFeatureStatusDiscontinuity = 1u << 2,
    MSHFFeatureStatusNonFiniteInput = 1u << 3,
    MSHFFeatureStatusSystemMix = 1u << 4,
};

/// Returns the exact fixed Feature payload size for a valid feature mask.
/// A zero result means the mask is empty or contains unsupported bits.
static inline uint16_t MSHFFeaturePayloadLength(uint32_t mask) {
    if (mask == 0 || (mask & ~MSHFFeatureMaskAll) != 0) {
        return 0;
    }
    uint16_t valueCount = 0;
    if (mask & MSHFFeatureMaskWaveform) {
        valueCount += MSHF_PROTOCOL_MAX_FEATURE_VALUES;
    }
    if (mask & MSHFFeatureMaskSpectrum) {
        valueCount += MSHF_PROTOCOL_MAX_FEATURE_VALUES;
    }
    return (uint16_t)(MSHF_PROTOCOL_FEATURE_PREFIX_SIZE +
                      valueCount * sizeof(float));
}

/// Decoded host-order header. Never overlay this structure on packet bytes.
/// All integer and floating-point values on the wire are little-endian.
///
/// Only the server fills in `serverInstanceID`: a client that sees it change starts
/// counting sequences again. In requests it means nothing.
typedef struct {
    uint16_t type;
    uint16_t payloadLength;
    uint64_t clientSessionID;
    uint64_t serverInstanceID;
    uint64_t sequence;
} MSHFPacketHeader;

/// One analyzed frame, as the server produces it and a client decodes it.
typedef struct {
    uint64_t streamEpoch;
    uint32_t presentFeatureMask;
    uint32_t status;
    float sampleRate;
    float rms;
    float peak;
    float waveform[MSHF_PROTOCOL_MAX_FEATURE_VALUES];
    float spectrum[MSHF_PROTOCOL_MAX_FEATURE_VALUES];
} MSHFFeatureFrame;

/// In-process delivery. From iOS 18 the server and SpringBoard's client share a
/// process, where a frame is a function call: no packets, socket or lease.
///
/// All functions run on `queue`, which a client's own queue should target.
typedef void (*MSHFFrameReceiver)(const MSHFFeatureFrame *frame);
typedef struct {
    dispatch_queue_t __unsafe_unretained queue;
    /// Subscribes, or changes what a session is subscribed to.
    void (*subscribe)(uint64_t sessionID, uint32_t featureMask,
                      uint16_t featureRate, uint16_t graceSeconds,
                      MSHFFrameReceiver receiver);
    void (*unsubscribe)(uint64_t sessionID);
} MSHFLocalServer;

/// Name of the server's exported `const MSHFLocalServer *(*)(void)`, for dlsym.
/// The result is null in a process that doesn't host the server.
#define MSHF_LOCAL_SERVER_SYMBOL "MSHFGetLocalServer"

static inline uint16_t MSHFReadU16(const uint8_t *bytes) {
    return (uint16_t)bytes[0] | ((uint16_t)bytes[1] << 8);
}

static inline uint32_t MSHFReadU32(const uint8_t *bytes) {
    return (uint32_t)bytes[0] | ((uint32_t)bytes[1] << 8) |
           ((uint32_t)bytes[2] << 16) | ((uint32_t)bytes[3] << 24);
}

static inline uint64_t MSHFReadU64(const uint8_t *bytes) {
    return (uint64_t)MSHFReadU32(bytes) |
           ((uint64_t)MSHFReadU32(bytes + 4) << 32);
}

static inline float MSHFReadF32(const uint8_t *bytes) {
    uint32_t bits = MSHFReadU32(bytes);
    float value;
    memcpy(&value, &bits, sizeof(value));
    return value;
}

static inline void MSHFWriteU16(uint8_t *bytes, uint16_t value) {
    bytes[0] = (uint8_t)value;
    bytes[1] = (uint8_t)(value >> 8);
}

static inline void MSHFWriteU32(uint8_t *bytes, uint32_t value) {
    bytes[0] = (uint8_t)value;
    bytes[1] = (uint8_t)(value >> 8);
    bytes[2] = (uint8_t)(value >> 16);
    bytes[3] = (uint8_t)(value >> 24);
}

static inline void MSHFWriteU64(uint8_t *bytes, uint64_t value) {
    MSHFWriteU32(bytes, (uint32_t)value);
    MSHFWriteU32(bytes + 4, (uint32_t)(value >> 32));
}

static inline void MSHFWriteF32(uint8_t *bytes, float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof(bits));
    MSHFWriteU32(bytes, bits);
}

/// Feature arrays. Both ends are little-endian, as the wire format is.
static inline void MSHFReadF32Array(const uint8_t *bytes, float *values,
                                    size_t count) {
    memcpy(values, bytes, count * sizeof(float));
}

static inline void MSHFWriteF32Array(uint8_t *bytes, const float *values,
                                     size_t count) {
    memcpy(bytes, values, count * sizeof(float));
}

static inline bool MSHFDecodeHeader(const uint8_t *bytes, size_t length,
                                    MSHFPacketHeader *header) {
    if (length < MSHF_PROTOCOL_HEADER_SIZE || memcmp(bytes, "MSH2", 4) != 0) {
        return false;
    }

    const uint8_t *cursor = bytes + 4;
    header->type = MSHFReadU16(cursor);
    cursor += sizeof(uint16_t);
    header->payloadLength = MSHFReadU16(cursor);
    cursor += sizeof(uint16_t);
    header->clientSessionID = MSHFReadU64(cursor);
    cursor += sizeof(uint64_t);
    header->serverInstanceID = MSHFReadU64(cursor);
    cursor += sizeof(uint64_t);
    header->sequence = MSHFReadU64(cursor);

    return length == (size_t)MSHF_PROTOCOL_HEADER_SIZE + header->payloadLength;
}

static inline void MSHFEncodeHeader(uint8_t *bytes, uint16_t type,
                                    uint16_t payloadLength,
                                    uint64_t clientSessionID,
                                    uint64_t serverInstanceID,
                                    uint64_t sequence) {
    memcpy(bytes, "MSH2", 4);
    uint8_t *cursor = bytes + 4;
    MSHFWriteU16(cursor, type);
    cursor += sizeof(uint16_t);
    MSHFWriteU16(cursor, payloadLength);
    cursor += sizeof(uint16_t);
    MSHFWriteU64(cursor, clientSessionID);
    cursor += sizeof(uint64_t);
    MSHFWriteU64(cursor, serverInstanceID);
    cursor += sizeof(uint64_t);
    MSHFWriteU64(cursor, sequence);
}

#endif
