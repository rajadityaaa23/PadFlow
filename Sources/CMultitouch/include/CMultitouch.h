#ifndef CMULTITOUCH_H
#define CMULTITOUCH_H

#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    float x;
    float y;
} MTPoint;

typedef struct {
    MTPoint position;
    MTPoint velocity;
} MTVector;

/*
 * Exact 96-byte C ABI layout for Apple's private MultitouchSupport.framework.
 * Keeping this in C guarantees alignment matches Apple's binary on arm64 & x86_64.
 */
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t pathIndex;
    int32_t state;            // 1: notTracking, 2: startInRange, 3: hoverInRange, 4: touching, 5: breakTouch, 6: linger, 7: outOfRange
    int32_t fingerID;
    int32_t handID;
    MTVector normalizedVector; // x, y in [0.0, 1.0], origin at bottom-left
    float zTotal;              // Contact area / force proxy
    int32_t field9;
    float angle;
    float majorAxis;           // Use for palm rejection (e.g., > 18.0 mm-scale units)
    float minorAxis;
    MTVector absoluteVector;   // Physical mm coordinates
    int32_t field14;
    int32_t field15;
    float zDensity;
} MTTouch;

typedef void *MTDeviceRef;
typedef int (*MTContactCallbackFunction)(
    MTDeviceRef device,
    MTTouch *touches,
    int32_t numTouches,
    double timestamp,
    int32_t frame
);

#ifdef __cplusplus
}
#endif

#endif /* CMULTITOUCH_H */
