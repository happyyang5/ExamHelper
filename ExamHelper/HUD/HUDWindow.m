#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "EHInternal.h"

/// 全局悬浮窗口：系统级窗口、截图时隐藏；是否穿透由 ehIgnoresHitTest 控制
@interface HUDWindow : UIWindow
@property (nonatomic, assign) BOOL ehIgnoresHitTest;
@end

@implementation HUDWindow
+ (BOOL)_isSystemWindow { return YES; }
- (BOOL)_isWindowServerHostingManaged { return NO; }
- (BOOL)_ignoresHitTest { return self.ehIgnoresHitTest; }
- (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }
@end

@interface UIWindow (EHPrivateContext)
- (unsigned int)_contextId;
@end

@interface HUDAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) NSMutableArray *windowHostingControllers;
@property (nonatomic, assign) UIBackgroundTaskIdentifier bgTask;
- (void)registerHostedWindow:(UIWindow *)w;
@end

@implementation HUDAppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    eh_log(@"[hud] didFinishLaunching iOS=%@ screen=%@",
           [[UIDevice currentDevice] systemVersion], NSStringFromCGRect([UIScreen mainScreen].bounds));

    // 先起静音音频保活，降低切后台后被挂起/回收的概率
    eh_start_keepalive();

    Class vcCls = NSClassFromString(@"HUDViewController");
    UIViewController *vc = vcCls ? [[vcCls alloc] init] : [[UIViewController alloc] init];
    eh_log(@"[hud] HUDViewController class=%@", vcCls ? @"ok" : @"nil");

    self.windowHostingControllers = [NSMutableArray array];
    self.bgTask = UIBackgroundTaskInvalid;

    // 面板窗口：全屏、穿透点击，只显示悬浮球和答案卡
    HUDWindow *w = [[HUDWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    w.ehIgnoresHitTest = YES;
    w.rootViewController = vc;
    w.windowLevel = 10000010.0;
    w.hidden = NO;
    w.backgroundColor = [UIColor clearColor];
    [w makeKeyAndVisible];
    self.window = w;
    [self registerHostedWindow:w];

    // 球区域拦截窗口：只覆盖悬浮球附近一小块，接住这一块的触摸（不让考试页误点）
    CGRect sb = [UIScreen mainScreen].bounds;
    CGRect ballRect = CGRectMake(sb.size.width - 74.0 - 8.0, sb.size.height * 0.40 - 8.0, 58.0 + 16.0, 58.0 + 16.0);
    HUDWindow *ballWin = [[HUDWindow alloc] initWithFrame:ballRect];
    ballWin.ehIgnoresHitTest = NO;
    ballWin.windowLevel = 10000011.0;
    ballWin.hidden = NO;
    ballWin.backgroundColor = [UIColor clearColor];
    UIViewController *blank = [[UIViewController alloc] init];
    blank.view.backgroundColor = [UIColor clearColor];
    ballWin.rootViewController = blank;
    [ballWin makeKeyAndVisible];
    [self registerHostedWindow:ballWin];

    eh_log(@"[hud] windows created hostedCount=%lu", (unsigned long)self.windowHostingControllers.count);
    return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    eh_log(@"[hud] didEnterBackground state=%ld", (long)application.applicationState);
    if (self.bgTask != UIBackgroundTaskInvalid) return;
    __weak typeof(self) weakSelf = self;
    self.bgTask = [[UIApplication sharedApplication] beginBackgroundTaskWithName:@"eh.hud"
                                                                 expirationHandler:^{
        eh_log(@"[hud] bgTask expiring");
        typeof(self) strongSelf = weakSelf;
        if (strongSelf && strongSelf.bgTask != UIBackgroundTaskInvalid) {
            [[UIApplication sharedApplication] endBackgroundTask:strongSelf.bgTask];
            strongSelf.bgTask = UIBackgroundTaskInvalid;
        }
    }];
    eh_log(@"[hud] beginBackgroundTask id=%lu", (unsigned long)self.bgTask);
}

- (void)applicationWillEnterForeground:(UIApplication *)application {
    eh_log(@"[hud] willEnterForeground");
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    eh_log(@"[hud] didBecomeActive");
}

- (void)applicationWillResignActive:(UIApplication *)application {
    eh_log(@"[hud] willResignActive");
}

- (void)applicationWillTerminate:(UIApplication *)application {
    eh_log(@"[hud] willTerminate");
}

- (void)applicationDidReceiveMemoryWarning:(UIApplication *)application {
    eh_log(@"[hud] didReceiveMemoryWarning");
}

- (void)registerHostedWindow:(UIWindow *)w {
    Class hostCls = NSClassFromString(@"SBSAccessibilityWindowHostingController");
    if (!hostCls) {
        eh_log(@"[hud] SBSAccessibilityWindowHostingController missing");
        return;
    }
    id host = [[hostCls alloc] init];
    if (!host) return;
    [self.windowHostingControllers addObject:host];
    unsigned int contextId = [w _contextId];
    double windowLevel = w.windowLevel;
    SEL sel = NSSelectorFromString(@"registerWindowWithContextID:atLevel:");
    if ([host respondsToSelector:sel]) {
        NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:"v@:Id"];
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        [inv setTarget:host];
        [inv setSelector:sel];
        [inv setArgument:&contextId atIndex:2];
        [inv setArgument:&windowLevel atIndex:3];
        [inv invoke];
        eh_log(@"[hud] hosted window ctx=%u level=%.0f", contextId, windowLevel);
    } else {
        eh_log(@"[hud] registerWindowWithContextID:atLevel: not available");
    }
}
@end
