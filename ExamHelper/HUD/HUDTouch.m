#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#include <math.h>

typedef struct __IOHIDEvent *IOHIDEventRef;
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;

extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern void IOHIDEventSystemClientRegisterEventCallback(IOHIDEventSystemClientRef client, void *callback, void *target, void *refcon);
extern void IOHIDEventSystemClientScheduleWithRunLoop(IOHIDEventSystemClientRef client, CFRunLoopRef runLoop, CFStringRef runLoopMode);
extern uint32_t IOHIDEventGetType(IOHIDEventRef event);
extern int IOHIDEventGetIntegerValue(IOHIDEventRef event, uint32_t field);
extern double IOHIDEventGetFloatValue(IOHIDEventRef event, uint32_t field);
extern CFArrayRef IOHIDEventGetChildren(IOHIDEventRef event);

static IOHIDEventSystemClientRef gEHClient = NULL;
static BOOL gEHDown = NO;
static CGPoint gEHDownPt = {0, 0};
static CGPoint gEHLastPt = {0, 0};
static CFAbsoluteTime gEHDownTime = 0;

static BOOL EHPointInBall(CGPoint p) {
    CGSize sb = [UIScreen mainScreen].bounds.size;
    CGFloat x = sb.width - 74.0;
    CGFloat y = sb.height * 0.40;
    CGRect hit = CGRectMake(x - 12.0, y - 12.0, 58.0 + 24.0, 58.0 + 24.0);
    return CGRectContainsPoint(hit, p);
}

static void EHHIDCallback(void *target, void *refcon, void *sender, IOHIDEventRef event) {
    if (IOHIDEventGetType(event) != 11) return;
    @autoreleasepool {
        CFArrayRef children = IOHIDEventGetChildren(event);
        CGSize screen = [UIScreen mainScreen].bounds.size;
        CGFloat scale = [UIScreen mainScreen].scale;
        CGPoint pt = gEHLastPt;
        BOOL anyTouch = NO;

        if (children) {
            CFIndex count = CFArrayGetCount(children);
            for (CFIndex i = 0; i < count; i++) {
                IOHIDEventRef child = (IOHIDEventRef)CFArrayGetValueAtIndex(children, i);
                if (IOHIDEventGetType(child) != 11) continue;
                int isTouch = IOHIDEventGetIntegerValue(child, (11 << 16) | 9);
                if (!isTouch) continue;
                double x = IOHIDEventGetFloatValue(child, (11 << 16) | 0);
                double y = IOHIDEventGetFloatValue(child, (11 << 16) | 1);
                if (x >= 0.0 && x <= 2.0 && y >= 0.0 && y <= 2.0) {
                    x *= screen.width;
                    y *= screen.height;
                } else if (x > screen.width * 1.5 && x <= screen.width * scale * 1.5) {
                    x /= scale;
                    y /= scale;
                }
                pt = CGPointMake(x, y);
                anyTouch = YES;
                break;
            }
        }

        if (anyTouch) {
            if (!gEHDown) {
                gEHDown = YES;
                gEHDownPt = pt;
                gEHDownTime = CFAbsoluteTimeGetCurrent();
            }
            gEHLastPt = pt;
            return;
        }

        if (gEHDown) {
            gEHDown = NO;
            double dt = CFAbsoluteTimeGetCurrent() - gEHDownTime;
            CGFloat dx = gEHLastPt.x - gEHDownPt.x;
            CGFloat dy = gEHLastPt.y - gEHDownPt.y;
            CGFloat dist = sqrt(dx * dx + dy * dy);
            if (dt <= 1.5 && dist <= 28.0 && EHPointInBall(gEHDownPt) && EHPointInBall(gEHLastPt)) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [[NSNotificationCenter defaultCenter] postNotificationName:@"EH.HUD.Tap" object:nil];
                });
            }
        }
    }
}

void eh_start_touch_monitor(void) {
    if (gEHClient) return;
    gEHClient = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!gEHClient) return;
    IOHIDEventSystemClientRegisterEventCallback(gEHClient, (void *)EHHIDCallback, NULL, NULL);
    IOHIDEventSystemClientScheduleWithRunLoop(gEHClient, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
}
