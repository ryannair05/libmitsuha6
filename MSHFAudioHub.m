#import "MSHFAudioHub.h"

#import "MSHFProtocol.h"
#import "MSHFViewInternal.h"

#import <QuartzCore/QuartzCore.h>
#import <arpa/inet.h>
#import <errno.h>
#import <fcntl.h>
#import <mach/mach_time.h>
#import <math.h>
#import <netinet/in.h>
#import <os/lock.h>
#import <stdlib.h>
#import <sys/socket.h>
#import <time.h>
#import <unistd.h>

/**
 Queue-owned transport/session state. Construction initializes the queue,
 timebase, and server address before publishing work; mutable transport fields
 then stay on `queue`. The unfair lock is the sole cross-queue data handoff:
 the hub queue publishes complete frames and the main queue copies them.
 */
typedef struct {
    dispatch_queue_t queue;
    dispatch_source_t readSource;
    dispatch_source_t subscriptionTimer;
    dispatch_source_t stalenessTimer;
    int socketDescriptor;
    uint64_t socketGeneration;
    uint64_t clientSessionID;
    uint64_t serverInstanceID;
    uint64_t requestSequence;
    uint64_t lastFeatureSequence;
    uint64_t lastFeatureNanoseconds;
    uint32_t featureMask;
    uint16_t featureRate;
    uint16_t graceSeconds;
    BOOL subscriptionActive;
    BOOL outputStale;
    BOOL serverResetPending;
    struct sockaddr_in serverAddress;
    mach_timebase_info_data_t timebase;
    os_unfair_lock latestFrameLock;
    MSHFFeatureFrame latestFrame;
    uint64_t latestGeneration;
    uint64_t deliveryEpoch;
    BOOL mainDeliveryPending;
} MSHFHubTransportState;

static MSHFHubTransportState MSHFHubTransport = {
    .socketDescriptor = -1,
    .featureRate = 24,
    .latestFrameLock = OS_UNFAIR_LOCK_INIT,
};

#define MSHFHubQueue MSHFHubTransport.queue
#define MSHFHubReadSource MSHFHubTransport.readSource
#define MSHFHubSubscriptionTimer MSHFHubTransport.subscriptionTimer
#define MSHFHubStalenessTimer MSHFHubTransport.stalenessTimer
#define MSHFHubSocket MSHFHubTransport.socketDescriptor
#define MSHFHubSocketGeneration MSHFHubTransport.socketGeneration
#define MSHFHubClientSessionID MSHFHubTransport.clientSessionID
#define MSHFHubServerInstanceID MSHFHubTransport.serverInstanceID
#define MSHFHubRequestSequence MSHFHubTransport.requestSequence
#define MSHFHubLastFeatureSequence MSHFHubTransport.lastFeatureSequence
#define MSHFHubLastFeatureNanoseconds MSHFHubTransport.lastFeatureNanoseconds
#define MSHFHubFeatureMask MSHFHubTransport.featureMask
#define MSHFHubFeatureRate MSHFHubTransport.featureRate
#define MSHFHubGraceSeconds MSHFHubTransport.graceSeconds
#define MSHFHubSubscriptionActive MSHFHubTransport.subscriptionActive
#define MSHFHubOutputStale MSHFHubTransport.outputStale
#define MSHFHubServerResetPending MSHFHubTransport.serverResetPending
#define MSHFHubServerAddress MSHFHubTransport.serverAddress
#define MSHFHubTimebase MSHFHubTransport.timebase
#define MSHFHubLatestFrameLock MSHFHubTransport.latestFrameLock
#define MSHFHubLatestFrame MSHFHubTransport.latestFrame
#define MSHFHubLatestGeneration MSHFHubTransport.latestGeneration
#define MSHFHubDeliveryEpoch MSHFHubTransport.deliveryEpoch
#define MSHFHubMainDeliveryPending MSHFHubTransport.mainDeliveryPending

static const NSUInteger MSHFHubViewCapacity = 32;
static const NSUInteger MSHFHubMaximumPacketsPerRead = 64;
static const uint64_t MSHFHubFeatureStaleNanoseconds =
    1500 * NSEC_PER_MSEC;
typedef struct {
    MSHFFeatureFrame frame;
    uint64_t frameGeneration;
    uint64_t deliveryEpoch;
} MSHFHubFrameSnapshot;

@interface MSHFAudioHub () {
  @public
    // Main-thread-owned registry, rendering, and configuration state.
    __weak MSHFView *_views[32];
    CADisplayLink *_displayLink;
    uint64_t _mainDeliveryEpoch;
    BOOL _configurationUpdatePending;
}
- (void)mshf_displayLinkDidFire:(CADisplayLink *)displayLink;
@end

static BOOL MSHFHubContainsView(MSHFAudioHub *hub, MSHFView *view) {
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        if (hub->_views[index] == view) {
            return YES;
        }
    }
    return NO;
}

static BOOL MSHFHubHasViews(MSHFAudioHub *hub) {
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        if (hub->_views[index] != nil) {
            return YES;
        }
    }
    return NO;
}

static uint64_t MSHFHubMonotonicNanoseconds(void) {
    if (MSHFHubTimebase.numer == 0 || MSHFHubTimebase.denom == 0) {
        struct timespec time = {0};
        if (clock_gettime(CLOCK_MONOTONIC, &time) != 0) {
            return 0;
        }
        return (uint64_t)time.tv_sec * NSEC_PER_SEC +
               (uint64_t)time.tv_nsec;
    }
    uint64_t ticks = mach_continuous_time();
    __uint128_t scaled = (__uint128_t)ticks * MSHFHubTimebase.numer;
    return (uint64_t)(scaled / MSHFHubTimebase.denom);
}

static BOOL MSHFHubAddressIsServer(const struct sockaddr_in *address) {
    return address && address->sin_family == AF_INET &&
           address->sin_addr.s_addr == htonl(INADDR_LOOPBACK) &&
           address->sin_port == htons(MSHF_PROTOCOL_PORT);
}

static void MSHFHubResetFeatureSequence(void) {
    MSHFHubLastFeatureSequence = 0;
}

static void MSHFHubCopyLatestFrame(MSHFHubFrameSnapshot *snapshot) {
    if (!snapshot) {
        return;
    }
    os_unfair_lock_lock(&MSHFHubLatestFrameLock);
    snapshot->frame = MSHFHubLatestFrame;
    snapshot->frameGeneration = MSHFHubLatestGeneration;
    snapshot->deliveryEpoch = MSHFHubDeliveryEpoch;
    os_unfair_lock_unlock(&MSHFHubLatestFrameLock);
}

static uint64_t MSHFHubCurrentFrameGeneration(void) {
    os_unfair_lock_lock(&MSHFHubLatestFrameLock);
    uint64_t generation = MSHFHubLatestGeneration;
    os_unfair_lock_unlock(&MSHFHubLatestFrameLock);
    return generation;
}

/** Invalidates the latest-frame slot across subscription lifetimes. */
static void MSHFHubAdvanceDeliveryEpoch(void) {
    os_unfair_lock_lock(&MSHFHubLatestFrameLock);
    ++MSHFHubDeliveryEpoch;
    memset(&MSHFHubLatestFrame, 0, sizeof(MSHFHubLatestFrame));
    ++MSHFHubLatestGeneration;
    os_unfair_lock_unlock(&MSHFHubLatestFrameLock);
}

static void MSHFHubResetViews(MSHFAudioHub *hub) {
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        MSHFView *view = hub->_views[index];
        [view mshf_resetAudioState];
    }
}

static void MSHFHubCloseSocket(void) {
    dispatch_source_t source = MSHFHubReadSource;
    MSHFHubReadSource = nil;
    MSHFHubSocket = -1;
    MSHFHubResetFeatureSequence();
    if (source) {
        dispatch_source_cancel(source);
    }
}

static void MSHFHubReadPackets(MSHFAudioHub *hub);

static BOOL MSHFHubOpenSocket(MSHFAudioHub *hub) {
    if (MSHFHubSocket >= 0) {
        return YES;
    }

    int descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (descriptor < 0) {
        return NO;
    }
    int flags = fcntl(descriptor, F_GETFL, 0);
    if (flags < 0 || fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) < 0) {
        close(descriptor);
        return NO;
    }

    struct sockaddr_in localAddress = {0};
    localAddress.sin_family = AF_INET;
    localAddress.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    localAddress.sin_port = 0;
    if (bind(descriptor, (const struct sockaddr *)&localAddress,
             sizeof(localAddress)) < 0) {
        close(descriptor);
        return NO;
    }

    dispatch_source_t readSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, descriptor, 0, MSHFHubQueue);
    if (!readSource) {
        close(descriptor);
        return NO;
    }

    uint64_t generation = ++MSHFHubSocketGeneration;
    MSHFHubSocket = descriptor;
    MSHFHubReadSource = readSource;
    dispatch_source_set_event_handler(readSource, ^{
      MSHFHubReadPackets(hub);
    });
    dispatch_source_set_cancel_handler(readSource, ^{
      close(descriptor);
      if (MSHFHubSocketGeneration == generation &&
          MSHFHubSocket == descriptor) {
          MSHFHubSocket = -1;
      }
    });
    dispatch_activate(readSource);
    return YES;
}

static BOOL MSHFHubSendPacket(uint16_t type, const uint8_t *payload,
                              uint16_t payloadLength) {
    if (MSHFHubSocket < 0 ||
        payloadLength >
            MSHF_PROTOCOL_MAX_PACKET_SIZE - MSHF_PROTOCOL_HEADER_SIZE) {
        return NO;
    }
    uint8_t packet[MSHF_PROTOCOL_MAX_PACKET_SIZE];
    MSHFEncodeHeader(packet, type, payloadLength, MSHFHubClientSessionID,
MSHFHubServerInstanceID, ++MSHFHubRequestSequence);
    if (payloadLength) {
        memcpy(packet + MSHF_PROTOCOL_HEADER_SIZE, payload, payloadLength);
    }
    ssize_t sent = sendto(MSHFHubSocket, packet,
                          MSHF_PROTOCOL_HEADER_SIZE + payloadLength, 0,
                          (const struct sockaddr *)&MSHFHubServerAddress,
                          sizeof(MSHFHubServerAddress));
    BOOL success =
        sent == (ssize_t)(MSHF_PROTOCOL_HEADER_SIZE + payloadLength);
    if (!success) {
        MSHFHubCloseSocket();
    }
    return success;
}

static void MSHFHubSendSubscribe(MSHFAudioHub *hub) {
    if (!MSHFHubSubscriptionActive || !MSHFHubOpenSocket(hub)) {
        return;
    }
    uint8_t payload[MSHF_PROTOCOL_SUBSCRIBE_PAYLOAD_SIZE] = {0};
    uint8_t *cursor = payload;
    MSHFWriteU32(cursor, MSHFHubFeatureMask);
    cursor += sizeof(uint32_t);
    MSHFWriteU16(cursor, MSHFHubFeatureRate);
    cursor += sizeof(uint16_t);
    MSHFWriteU16(cursor, MSHFHubGraceSeconds);
    MSHFHubSendPacket(MSHFMessageTypeSubscribe, payload, sizeof(payload));
}

static void MSHFHubBeginSubscription(MSHFAudioHub *hub) {
    if (!MSHFHubSubscriptionActive) {
        return;
    }
    if (MSHFHubClientSessionID == 0) {
        arc4random_buf(&MSHFHubClientSessionID,
                      sizeof(MSHFHubClientSessionID));
        if (MSHFHubClientSessionID == 0) {
            MSHFHubClientSessionID = 1;
        }
    }
    MSHFHubLastFeatureNanoseconds = MSHFHubMonotonicNanoseconds();
    MSHFHubOutputStale = NO;
    MSHFHubSendSubscribe(hub);
}

/**
 Coalesces feature packets into at most one outstanding main-queue delivery.

 Threading: Called only on `MSHFHubQueue`. The main block takes a bounded lock
 long enough to copy the newest complete frame, then applies that copy to
 weakly registered views after unlocking. A generation change schedules
 exactly one follow-up so the newest frame cannot become stranded.
 */
static void MSHFHubScheduleMainDelivery(MSHFAudioHub *hub) {
    if (MSHFHubMainDeliveryPending) {
        return;
    }
    MSHFHubMainDeliveryPending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
      // Snapshot when main actually begins the delivery. This makes a busy
      // main queue consume the newest frame instead of replaying the frame
      // that originally scheduled this block.
      MSHFHubFrameSnapshot snapshot = {0};
      MSHFHubCopyLatestFrame(&snapshot);
      if (hub->_mainDeliveryEpoch != snapshot.deliveryEpoch) {
          hub->_mainDeliveryEpoch = snapshot.deliveryEpoch;
          MSHFHubResetViews(hub);
      }
      for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
          MSHFView *view = hub->_views[index];
          if (view.isMSHFRunning) {
              [view mshf_applyFeatureFrame:&snapshot.frame];
          }
      }
      hub->_displayLink.paused = NO;

      uint64_t deliveredGeneration = snapshot.frameGeneration;
      dispatch_async(MSHFHubQueue, ^{
        MSHFHubMainDeliveryPending = NO;
        if (MSHFHubCurrentFrameGeneration() != deliveredGeneration) {
            MSHFHubScheduleMainDelivery(hub);
        }
      });
    });
}

static void MSHFHubPublishFrame(MSHFAudioHub *hub,
                                const MSHFFeatureFrame *frame) {
    BOOL advancesDeliveryEpoch = MSHFHubServerResetPending;
    MSHFHubServerResetPending = NO;
    os_unfair_lock_lock(&MSHFHubLatestFrameLock);
    if (advancesDeliveryEpoch) {
        ++MSHFHubDeliveryEpoch;
    }
    MSHFHubLatestFrame = *frame;
    ++MSHFHubLatestGeneration;
    os_unfair_lock_unlock(&MSHFHubLatestFrameLock);
    MSHFHubScheduleMainDelivery(hub);
}

static BOOL MSHFHubDecodeFeature(const uint8_t *payload, uint16_t length,
                                 uint64_t sequence,
                                 MSHFFeatureFrame *frame) {
    if (!payload || !frame || length < MSHF_PROTOCOL_FEATURE_PREFIX_SIZE) {
        return NO;
    }
    memset(frame, 0, sizeof(*frame));
    frame->sequence = sequence;
    const uint8_t *cursor = payload;
    frame->streamEpoch = MSHFReadU64(cursor);
    cursor += sizeof(uint64_t);
    frame->presentFeatureMask = MSHFReadU32(cursor);
    cursor += sizeof(uint32_t);
    frame->status = MSHFReadU32(cursor);
    cursor += sizeof(uint32_t);
    frame->sampleRate = MSHFReadF32(cursor);
    cursor += sizeof(float);
    frame->rms = MSHFReadF32(cursor);
    cursor += sizeof(float);
    frame->peak = MSHFReadF32(cursor);
    cursor += sizeof(float);

    if (frame->sequence == 0 || frame->streamEpoch == 0 ||
        frame->sequence <= MSHFHubLastFeatureSequence ||
        frame->presentFeatureMask == 0 ||
        (frame->presentFeatureMask & ~MSHFFeatureMaskAll) != 0 ||
        !isfinite(frame->sampleRate) || frame->sampleRate <= 0 ||
        !isfinite(frame->rms) || !isfinite(frame->peak)) {
        return NO;
    }
    uint16_t expectedLength =
        MSHFFeaturePayloadLength(frame->presentFeatureMask);
    if (expectedLength == 0 || length != expectedLength) {
        return NO;
    }

    if (frame->presentFeatureMask & MSHFFeatureMaskWaveform) {
        for (uint16_t index = 0;
             index < MSHF_PROTOCOL_MAX_FEATURE_VALUES; ++index) {
            float value = MSHFReadF32(cursor);
            if (!isfinite(value) || value < -1.001f || value > 1.001f) {
                return NO;
            }
            frame->waveform[index] = value;
            cursor += sizeof(float);
        }
    }
    if (frame->presentFeatureMask & MSHFFeatureMaskSpectrum) {
        for (uint16_t index = 0;
             index < MSHF_PROTOCOL_MAX_FEATURE_VALUES; ++index) {
            float value = MSHFReadF32(cursor);
            if (!isfinite(value) || value < -0.001f || value > 1.001f) {
                return NO;
            }
            frame->spectrum[index] = value;
            cursor += sizeof(float);
        }
    }
    return cursor == payload + length;
}

static void MSHFHubHandlePacket(MSHFAudioHub *hub, const uint8_t *packet,
                                size_t length,
                                const struct sockaddr_in *address) {
    if (!MSHFHubAddressIsServer(address)) {
        return;
    }
    MSHFPacketHeader header = {0};
    if (!MSHFDecodeHeader(packet, length, &header) ||
        header.clientSessionID != MSHFHubClientSessionID ||
        header.serverInstanceID == 0) {
        return;
    }

    if (MSHFHubServerInstanceID != 0 &&
        MSHFHubServerInstanceID != header.serverInstanceID) {
        MSHFHubResetFeatureSequence();
        MSHFHubServerResetPending = YES;
    }
    MSHFHubServerInstanceID = header.serverInstanceID;

    const uint8_t *payload = packet + MSHF_PROTOCOL_HEADER_SIZE;
    if (header.type != MSHFMessageTypeFeature) {
        return;
    }

    MSHFFeatureFrame frame;
    if (MSHFHubDecodeFeature(payload, header.payloadLength, header.sequence,
                             &frame)) {
        MSHFHubLastFeatureSequence = frame.sequence;
        MSHFHubLastFeatureNanoseconds = MSHFHubMonotonicNanoseconds();
        MSHFHubOutputStale = NO;
        MSHFHubPublishFrame(hub, &frame);
    }
}

static void MSHFHubReadPackets(MSHFAudioHub *hub) {
    for (NSUInteger count = 0; count < MSHFHubMaximumPacketsPerRead; ++count) {
        uint8_t packet[MSHF_PROTOCOL_MAX_PACKET_SIZE];
        struct sockaddr_in address = {0};
        socklen_t addressLength = sizeof(address);
        ssize_t received = recvfrom(MSHFHubSocket, packet, sizeof(packet), 0,
                                    (struct sockaddr *)&address,
                                    &addressLength);
        if (received < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
                break;
            }
            MSHFHubCloseSocket();
            break;
        }
        if (received > 0 && addressLength == sizeof(address)) {
            MSHFHubHandlePacket(hub, packet, (size_t)received, &address);
        }
    }
}

/** Creates queue-owned lease timers, retrying missing resources on updates. */
static void MSHFHubEnsureTimers(MSHFAudioHub *hub) {
    if (!MSHFHubSubscriptionTimer) {
        dispatch_source_t timer = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_TIMER, 0, 0, MSHFHubQueue);
        if (timer) {
            MSHFHubSubscriptionTimer = timer;
            dispatch_source_set_event_handler(timer, ^{
              if (MSHFHubSubscriptionActive) {
                  MSHFHubSendSubscribe(hub);
              }
            });
            dispatch_source_set_timer(timer, DISPATCH_TIME_FOREVER,
                                      DISPATCH_TIME_FOREVER, 0);
            dispatch_activate(timer);
        }
    }

    if (!MSHFHubStalenessTimer) {
        dispatch_source_t timer = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_TIMER, 0, 0, MSHFHubQueue);
        if (timer) {
            MSHFHubStalenessTimer = timer;
            dispatch_source_set_event_handler(timer, ^{
              if (!MSHFHubSubscriptionActive || MSHFHubOutputStale ||
                  !MSHFHubLastFeatureNanoseconds) {
                  return;
              }
              uint64_t now = MSHFHubMonotonicNanoseconds();
              if (now - MSHFHubLastFeatureNanoseconds <=
                  MSHFHubFeatureStaleNanoseconds) {
                  return;
              }
              MSHFHubOutputStale = YES;
              uint64_t staleGeneration = MSHFHubCurrentFrameGeneration();
              dispatch_async(dispatch_get_main_queue(), ^{
                if (MSHFHubCurrentFrameGeneration() == staleGeneration) {
                    MSHFHubResetViews(hub);
                }
              });
            });
            dispatch_source_set_timer(timer, DISPATCH_TIME_FOREVER,
                                      DISPATCH_TIME_FOREVER, 0);
            dispatch_activate(timer);
        }
    }
}

@implementation MSHFAudioHub

+ (instancetype)sharedHub {
    static MSHFAudioHub *hub;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
      hub = [[self alloc] init];
    });
    return hub;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        kern_return_t timebaseResult = mach_timebase_info(&MSHFHubTimebase);
        if (timebaseResult != KERN_SUCCESS || MSHFHubTimebase.numer == 0 ||
            MSHFHubTimebase.denom == 0) {
            memset(&MSHFHubTimebase, 0, sizeof(MSHFHubTimebase));
        }
        MSHFHubQueue = dispatch_queue_create(
            "com.ryannair05.libmitsuha6.audiohub", DISPATCH_QUEUE_SERIAL);

        memset(&MSHFHubServerAddress, 0, sizeof(MSHFHubServerAddress));
        MSHFHubServerAddress.sin_family = AF_INET;
        MSHFHubServerAddress.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        MSHFHubServerAddress.sin_port = htons(MSHF_PROTOCOL_PORT);

        dispatch_async(MSHFHubQueue, ^{
          MSHFHubEnsureTimers(self);
        });
    }
    return self;
}

- (void)mshf_ensureDisplayLink {
    NSAssert([NSThread isMainThread], @"Display link must be main-thread owned");
    if (_displayLink) {
        return;
    }
    _displayLink =
        [CADisplayLink displayLinkWithTarget:self
                                    selector:@selector(mshf_displayLinkDidFire:)];
    [_displayLink addToRunLoop:NSRunLoop.mainRunLoop
                       forMode:NSRunLoopCommonModes];
    _displayLink.paused = YES;
}

- (void)mshf_updateConfiguration {
    NSAssert([NSThread isMainThread], @"View configuration must be read on main");
    uint32_t mask = 0;
    NSInteger rate = 5;
    BOOL warm = NO;
    NSUInteger count = 0;
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        MSHFView *view = _views[index];
        if (!view.isMSHFRunning) {
            continue;
        }
        ++count;
        mask |= view.audioFeatureMode == MSHFAudioFeatureModeSpectrum
                    ? MSHFFeatureMaskSpectrum
                    : MSHFFeatureMaskWaveform;
        rate = MAX(rate, view.preferredFramesPerSecond);
        warm = warm || view.keepsAudioCaptureWarm;
    }
    rate = MIN(MAX(rate, 5), 60);

    [self mshf_ensureDisplayLink];
    _displayLink.preferredFrameRateRange =
        CAFrameRateRangeMake(MAX(5, rate / 2), rate, rate);
    if (count == 0) {
        _displayLink.paused = YES;
    }

    dispatch_async(MSHFHubQueue, ^{
      MSHFHubEnsureTimers(self);
      BOOL wasActive = MSHFHubSubscriptionActive;
      MSHFHubFeatureMask = mask;
      MSHFHubFeatureRate = (uint16_t)rate;
      MSHFHubGraceSeconds = warm ? 10 : 0;
      MSHFHubSubscriptionActive = count > 0;
      if (wasActive != MSHFHubSubscriptionActive) {
          MSHFHubAdvanceDeliveryEpoch();
      }

      if (!MSHFHubSubscriptionActive) {
          if (wasActive && MSHFHubSocket >= 0) {
              MSHFHubSendPacket(MSHFMessageTypeUnsubscribe, NULL, 0);
          }
          if (MSHFHubSubscriptionTimer) {
              dispatch_source_set_timer(MSHFHubSubscriptionTimer,
                                        DISPATCH_TIME_FOREVER,
                                        DISPATCH_TIME_FOREVER, 0);
          }
          if (MSHFHubStalenessTimer) {
              dispatch_source_set_timer(MSHFHubStalenessTimer,
                                        DISPATCH_TIME_FOREVER,
                                        DISPATCH_TIME_FOREVER, 0);
          }
          MSHFHubCloseSocket();
      } else {
          if (MSHFHubSubscriptionTimer) {
              dispatch_source_set_timer(
                  MSHFHubSubscriptionTimer,
                  dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC),
                  5 * NSEC_PER_SEC,
                  100 * NSEC_PER_MSEC);
          }
          if (MSHFHubStalenessTimer) {
              dispatch_source_set_timer(
                  MSHFHubStalenessTimer,
                  dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC),
                  500 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
          }
          if (!wasActive) {
              MSHFHubBeginSubscription(self);
          } else {
              MSHFHubSendSubscribe(self);
          }
      }
    });
}

- (BOOL)registerView:(MSHFView *)view {
    if (![NSThread isMainThread]) {
        NSAssert(NO, @"View registration must run on main");
        return NO;
    }
    BOOL registered = MSHFHubContainsView(self, view);
    if (!registered) {
        for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
            if (_views[index] == nil) {
                _views[index] = view;
                registered = YES;
                break;
            }
        }
    }
    if (registered) {
        [self mshf_updateConfiguration];
    }
    return registered;
}

- (void)unregisterView:(MSHFView *)view {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self unregisterView:view];
        });
        return;
    }
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        if (_views[index] == view) {
            _views[index] = nil;
        }
    }
    [self mshf_updateConfiguration];
}

- (void)pruneDeallocatedViews {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self pruneDeallocatedViews];
        });
        return;
    }
    // Zeroing-weak slots are already nil after the view finishes deallocating.
    [self mshf_updateConfiguration];
}

- (void)viewConfigurationDidChange:(MSHFView *)view {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self viewConfigurationDidChange:view];
        });
        return;
    }
    if (!MSHFHubContainsView(self, view) || _configurationUpdatePending) {
        return;
    }
    _configurationUpdatePending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
      self->_configurationUpdatePending = NO;
      [self mshf_updateConfiguration];
    });
}

- (void)setViewsNeedDisplay {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self setViewsNeedDisplay];
        });
        return;
    }
    if (MSHFHubHasViews(self)) {
        [self mshf_ensureDisplayLink];
        _displayLink.paused = NO;
    }
}

- (void)mshf_displayLinkDidFire:(CADisplayLink *)displayLink {
    BOOL remainsDirty = NO;
    for (NSUInteger index = 0; index < MSHFHubViewCapacity; ++index) {
        MSHFView *view = _views[index];
        if (view.isMSHFRunning) {
            remainsDirty |=
                [view mshf_renderIfNeededAtTimestamp:displayLink.timestamp];
        }
    }
    if (!remainsDirty) {
        displayLink.paused = YES;
    }
}

@end
