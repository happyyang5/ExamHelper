#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <spawn.h>
#import <sys/wait.h>
#import <sys/resource.h>
#import <unistd.h>
#import <signal.h>
#import <notify.h>
#import <string.h>
#include <limits.h>

extern char **environ;

extern int posix_spawnattr_set_persona_np(const posix_spawnattr_t * __restrict, uid_t uid, uint32_t flags);
extern int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t * __restrict, uid_t uid);
extern int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t * __restrict, uid_t gid);
#define EH_POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE 1

extern void GSInitialize(void);
extern void GSEventInitialize(Boolean registerPurple);
extern void GSEventPushRunLoopMode(CFStringRef mode);
extern void BKSDisplayServicesStart(void);
extern void UIApplicationInitialize(void);
extern void UIApplicationInstantiateSingleton(id aclass);
extern int memorystatus_control(uint32_t command, int32_t pid, uint32_t flags, void *buffer, size_t buffersize);

static NSString * const kEHDir = @"/var/mobile/Library/Caches/com.amcc.examhelper.ios";
static NSString * const kEHPidPath = @"/var/mobile/Library/Caches/com.amcc.examhelper.ios/hud.pid";

static BOOL eh_pid_running(void) {
    NSString *s = [NSString stringWithContentsOfFile:kEHPidPath encoding:NSUTF8StringEncoding error:nil];
    if (!s) return NO;
    pid_t pid = (pid_t)[s intValue];
    if (pid <= 0) return NO;
    return kill(pid, 0) == 0;
}

int eh_is_hud_running(void) {
    return eh_pid_running() ? 1 : 0;
}

void eh_exit_hud(void) {
    NSString *s = [NSString stringWithContentsOfFile:kEHPidPath encoding:NSUTF8StringEncoding error:nil];
    if (s) {
        pid_t pid = (pid_t)[s intValue];
        if (pid > 0) kill(pid, SIGKILL);
    }
    unlink([kEHPidPath UTF8String]);
}

static int eh_spawn_self(NSString *arg, BOOL pgroup) {
    char exePath[PATH_MAX];
    uint32_t sz = sizeof(exePath);
    if (_NSGetExecutablePath(exePath, &sz) != 0) return -1;

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_set_persona_np(&attr, 99, EH_POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE);
    posix_spawnattr_set_persona_uid_np(&attr, 0);
    posix_spawnattr_set_persona_gid_np(&attr, 0);
    if (pgroup) {
        posix_spawnattr_setpgroup(&attr, 0);
        posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP);
    }
    const char *carg = [arg UTF8String];
    const char *args[] = { exePath, carg, NULL };
    pid_t pid = 0;
    int rc = posix_spawn(&pid, exePath, NULL, &attr, (char * const *)args, environ);
    posix_spawnattr_destroy(&attr);
    if (rc != 0) return -rc;
    if (pgroup) {
        int st = 0;
        waitpid(pid, &st, WNOHANG);
    }
    return 0;
}

/// 返回 0 成功；非 0 表示失败（普通沙盒安装下一般返回负值）
int eh_set_hud_enabled(int enabled) {
    if (!enabled) {
        eh_spawn_self(@"-exit", NO);
        eh_exit_hud();
        return 0;
    }
    eh_spawn_self(@"-exit", NO);
    usleep(120 * 1000);
    return eh_spawn_self(@"-hud", YES);
}

extern void eh_start_touch_monitor(void);

UIImage * _Nullable eh_capture_screen_image(void) {
    static void *sym = NULL;
    static BOOL tried = NO;
    if (!tried) {
        tried = YES;
        sym = dlsym(RTLD_DEFAULT, "UIGetScreenImage");
        if (!sym) {
            void *h = dlopen("/System/Library/Frameworks/UIKit.framework/UIKit", RTLD_LAZY);
            if (h) sym = dlsym(h, "UIGetScreenImage");
        }
    }
    if (!sym) return nil;
    typedef CGImageRef (*Fn)(void);
    Fn fn = (Fn)sym;
    CGImageRef cg = fn();
    if (!cg) return nil;
    UIImage *img = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return img;
}

int eh_trigger_system_screenshot(void) {
    Class cls = NSClassFromString(@"SBScreenShotter");
    if (!cls) return 0;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    SEL shSel = NSSelectorFromString(@"sharedInstance");
    if (![cls respondsToSelector:shSel]) return 0;
    id inst = [cls performSelector:shSel];
    SEL saveSel = NSSelectorFromString(@"saveScreenshot:");
    if (!inst || ![inst respondsToSelector:saveSel]) return 0;
    NSMethodSignature *sig = [inst methodSignatureForSelector:saveSel];
    if (!sig) return 0;
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    [inv setTarget:inst];
    [inv setSelector:saveSel];
    BOOL flash = NO;
    [inv setArgument:&flash atIndex:2];
    [inv invoke];
#pragma clang diagnostic pop
    return 1;
}

void eh_run_hud_main(int argc, char *argv[]) {
    @autoreleasepool {
        [[NSFileManager defaultManager] createDirectoryAtPath:kEHDir
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *pidStr = [NSString stringWithFormat:@"%d", getpid()];
        [pidStr writeToFile:kEHPidPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        chown([kEHPidPath UTF8String], 501, 501);

        setpriority(PRIO_PROCESS, 0, -20);
        memorystatus_control(5, getpid(), 18, NULL, 0);

        dlopen("/System/Library/PrivateFrameworks/GraphicsServices.framework/GraphicsServices", RTLD_LAZY);
        dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_LAZY);
        dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LAZY);

        [UIScreen initialize];
        CFRunLoopGetCurrent();
        GSInitialize();
        BKSDisplayServicesStart();
        UIApplicationInitialize();
        UIApplicationInstantiateSingleton(objc_getClass("UIApplication"));

        Class delCls = NSClassFromString(@"HUDAppDelegate");
        static id ehHudDelegate = nil;
        ehHudDelegate = delCls ? [[delCls alloc] init] : nil;
        [UIApplication.sharedApplication setDelegate:ehHudDelegate];

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        SEL accSel = NSSelectorFromString(@"_accessibilityInit");
        if ([UIApplication.sharedApplication respondsToSelector:accSel]) {
            [UIApplication.sharedApplication performSelector:accSel];
        }
#pragma clang diagnostic pop

        [NSRunLoop currentRunLoop];
        GSEventInitialize(0);
        GSEventPushRunLoopMode(kCFRunLoopDefaultMode);

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        SEL runSel = NSSelectorFromString(@"__completeAndRunAsPlugin");
        if ([UIApplication.sharedApplication respondsToSelector:runSel]) {
            [UIApplication.sharedApplication performSelector:runSel];
        }
#pragma clang diagnostic pop

        eh_start_touch_monitor();

        static int bootToken = 0;
        notify_register_dispatch("SBSpringBoardDidLaunchNotification", &bootToken, dispatch_get_main_queue(), ^(int token) {
            notify_cancel(token);
            unlink([kEHPidPath UTF8String]);
            exit(0);
        });

        CFRunLoopRun();
    }
}
