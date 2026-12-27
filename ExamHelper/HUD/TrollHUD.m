#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <spawn.h>
#import <sys/wait.h>
#import <sys/resource.h>
#import <sys/sysctl.h>
#import <sys/stat.h>
#import <sys/utsname.h>
#import <fcntl.h>
#import <unistd.h>
#import <signal.h>
#import <errno.h>
#import <notify.h>
#import <string.h>
#import <time.h>
#import <stdarg.h>
#import <stdlib.h>
#import <limits.h>
#import <mach/mach.h>
#import <mach/task_info.h>
#import <IOSurface/IOSurfaceRef.h>
#import <CoreVideo/CoreVideo.h>
#import "EHInternal.h"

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
static NSString * const kEHLogPath = @"/var/mobile/Library/Caches/com.amcc.examhelper.ios/hud.log";
static NSString * const kEHBeatPath = @"/var/mobile/Library/Caches/com.amcc.examhelper.ios/hud.beat";
static NSString * const kEHWatchPidPath = @"/var/mobile/Library/Caches/com.amcc.examhelper.ios/hud.watch.pid";

static void eh_harden_process(const char *who);

// MARK: - 诊断日志

static void eh_write_raw(const char *s, size_t n) {
    int fd = open([kEHLogPath UTF8String], O_WRONLY | O_CREAT | O_APPEND, 0666);
    if (fd < 0) return;
    struct stat st;
    if (fstat(fd, &st) == 0 && st.st_size > 256 * 1024) {
        ftruncate(fd, 0);
        lseek(fd, 0, SEEK_SET);
        const char *mark = "---- log rotated ----\n";
        write(fd, mark, strlen(mark));
    }
    write(fd, s, n);
    close(fd);
    chmod([kEHLogPath UTF8String], 0666);
    if (getuid() == 0) chown([kEHLogPath UTF8String], 501, 501);
}

void eh_log_s(NSString *msg) {
    if (!msg) return;
    time_t t = time(NULL);
    struct tm tmv;
    localtime_r(&t, &tmv);
    char ts[24];
    strftime(ts, sizeof(ts), "%m-%d %H:%M:%S", &tmv);
    NSString *line = [NSString stringWithFormat:@"%s [%d/%d] %@\n", ts, (int)getpid(), (int)getuid(), msg];
    NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding];
    eh_write_raw((const char *)d.bytes, d.length);
}

void eh_log(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    eh_log_s(msg);
}

static void eh_signal_handler(int sig, siginfo_t *info, void *uctx) {
    char buf[192];
    int n = snprintf(buf, sizeof(buf), "!!! FATAL signal=%d addr=%p pid=%d uid=%d\n",
                     sig, info ? info->si_addr : NULL, (int)getpid(), (int)getuid());
    int fd = open([kEHLogPath UTF8String], O_WRONLY | O_CREAT | O_APPEND, 0666);
    if (fd >= 0) {
        write(fd, buf, n);
        close(fd);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

static void eh_install_crash_handlers(void) {
    int sigs[] = { SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGFPE, SIGTRAP, SIGTERM };
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = eh_signal_handler;
    sa.sa_flags = SA_SIGINFO | SA_RESETHAND;
    sigemptyset(&sa.sa_mask);
    for (size_t i = 0; i < sizeof(sigs) / sizeof(sigs[0]); i++) {
        sigaction(sigs[i], &sa, NULL);
    }
}

// MARK: - HUD 心跳（给 watchdog 判断是否被挂起）

void eh_write_heartbeat(void) {
    NSString *s = [NSString stringWithFormat:@"%ld", (long)time(NULL)];
    // 先写临时文件再 rename 原子替换：旧写法直接覆盖，watchdog 可能刚好读到被 truncate 的空文件，
    // 于是把活得好好的 HUD 判成「心跳停摆 9999s」杀掉重启（21:03:38 那次误杀就是这么来的）。
    NSString *tmp = [kEHBeatPath stringByAppendingString:@".tmp"];
    BOOL ok = [s writeToFile:tmp atomically:NO encoding:NSUTF8StringEncoding error:nil];
    if (ok) {
        chmod(tmp.UTF8String, 0666);
        if (getuid() == 0) chown(tmp.UTF8String, 501, 501);
        if (rename(tmp.UTF8String, kEHBeatPath.UTF8String) != 0) ok = NO;
    }
    if (!ok) {
        [s writeToFile:kEHBeatPath atomically:NO encoding:NSUTF8StringEncoding error:nil];
        chmod(kEHBeatPath.UTF8String, 0666);
        if (getuid() == 0) chown(kEHBeatPath.UTF8String, 501, 501);
    }
}

static long eh_read_heartbeat(void) {
    NSString *s = [NSString stringWithContentsOfFile:kEHBeatPath encoding:NSUTF8StringEncoding error:nil];
    if (!s) return 0;
    return (long)[s longLongValue];
}

// MARK: - 属主修复

void eh_fix_data_ownership(void) {
    if (getuid() != 0) return;
    @autoreleasepool {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray *names = [fm contentsOfDirectoryAtPath:kEHDir error:nil];
        for (NSString *n in names) {
            if ([n isEqualToString:@"hud.pid"]) continue;
            NSString *p = [kEHDir stringByAppendingPathComponent:n];
            BOOL isDir = NO;
            if ([fm fileExistsAtPath:p isDirectory:&isDir] && isDir) {
                chown(p.UTF8String, 501, 501);
                chmod(p.UTF8String, 0755);
            } else {
                chown(p.UTF8String, 501, 501);
                chmod(p.UTF8String, 0666);
            }
        }
        chown(kEHDir.UTF8String, 501, 501);
        chmod(kEHDir.UTF8String, 0755);
    }
}

// MARK: - PID 存活判断（关键：跨 uid 的 kill(pid, 0) 会返回 EPERM，也代表活着）

static pid_t eh_pid_from_file(void) {
    NSString *s = [NSString stringWithContentsOfFile:kEHPidPath encoding:NSUTF8StringEncoding error:nil];
    if (!s) return -1;
    return (pid_t)[s intValue];
}

static BOOL eh_pid_alive(pid_t pid) {
    if (pid <= 0) return NO;
    if (kill(pid, 0) == 0) return YES;
    return errno == EPERM;
}

int eh_is_hud_running(void) {
    pid_t pid = eh_pid_from_file();
    if (pid <= 0) return 0;
    return eh_pid_alive(pid) ? 1 : 0;
}

/// 守护进程是否在运行（它在的话，HUD 掉了由它负责拉起，主 App 不要重复拉起）
int eh_is_watchdog_running(void) {
    NSString *s = [NSString stringWithContentsOfFile:kEHWatchPidPath encoding:NSUTF8StringEncoding error:nil];
    if (!s) return 0;
    pid_t pid = (pid_t)[s intValue];
    if (pid <= 0) return 0;
    return eh_pid_alive(pid) ? 1 : 0;
}

/// 杀掉本 App 的所有 root 进程实例（-hud / 残留的 -exit），仅 root 调用有效
static int eh_kill_other_root_instances(void) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t len = 0;
    if (sysctl(mib, 4, NULL, &len, NULL, 0) != 0 || len == 0) return 0;
    struct kinfo_proc *procs = (struct kinfo_proc *)malloc(len);
    if (!procs) return 0;
    if (sysctl(mib, 4, procs, &len, NULL, 0) != 0) {
        free(procs);
        return 0;
    }
    int n = (int)(len / sizeof(struct kinfo_proc));
    int killed = 0;
    pid_t me = getpid();
    for (int i = 0; i < n; i++) {
        struct kinfo_proc *p = &procs[i];
        pid_t pid = p->kp_proc.p_pid;
        if (pid <= 0 || pid == me) continue;
        if (p->kp_eproc.e_ucred.cr_uid != 0) continue;
        char name[32];
        strncpy(name, p->kp_proc.p_comm, sizeof(name) - 1);
        name[sizeof(name) - 1] = 0;
        if (strncmp(name, "ExamHelper", 10) != 0) continue;
        if (kill(pid, SIGKILL) == 0) {
            killed++;
            eh_log(@"kill root instance pid=%d", (int)pid);
        }
    }
    free(procs);
    return killed;
}

/// 读取指定 pid 的 argv[1]（例如 "-hud" / "-watch" / "-exit"），读不到则空串
static void eh_proc_arg1(pid_t pid, char *out, size_t outSize) {
    if (outSize == 0) return;
    out[0] = 0;
    int mib[3] = { CTL_KERN, KERN_PROCARGS2, pid };
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size < sizeof(int) || size > 128 * 1024) return;
    char *buf = (char *)malloc(size);
    if (!buf) return;
    if (sysctl(mib, 3, buf, &size, NULL, 0) != 0) {
        free(buf);
        return;
    }
    int argc = 0;
    memcpy(&argc, buf, sizeof(argc));
    if (argc < 2) {
        free(buf);
        return;
    }
    size_t off = sizeof(argc);
    while (off < size && buf[off] != 0) off++;          // 跳过 exec_path
    while (off < size && buf[off] == 0) off++;          // 跳过填充 0，到 argv[0]
    while (off < size && buf[off] != 0) off++;          // 跳过 argv[0]
    while (off < size && buf[off] == 0) off++;          // 到 argv[1]
    if (off < size) {
        size_t i = 0;
        while (off + i < size && buf[off + i] != 0 && i + 1 < outSize) {
            out[i] = buf[off + i];
            i++;
        }
        out[i] = 0;
    }
    free(buf);
}

/// 杀掉本 App 所有 root 实例中、argv[1] 等于 wanted 的进程（不含自己）。仅 root 调用有效。
static int eh_kill_root_instances_with_arg(const char *wanted) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t len = 0;
    if (sysctl(mib, 4, NULL, &len, NULL, 0) != 0 || len == 0) return 0;
    struct kinfo_proc *procs = (struct kinfo_proc *)malloc(len);
    if (!procs) return 0;
    if (sysctl(mib, 4, procs, &len, NULL, 0) != 0) {
        free(procs);
        return 0;
    }
    int n = (int)(len / sizeof(struct kinfo_proc));
    int killed = 0;
    pid_t me = getpid();
    for (int i = 0; i < n; i++) {
        struct kinfo_proc *p = &procs[i];
        pid_t pid = p->kp_proc.p_pid;
        if (pid <= 0 || pid == me) continue;
        if (p->kp_eproc.e_ucred.cr_uid != 0) continue;
        char name[32];
        strncpy(name, p->kp_proc.p_comm, sizeof(name) - 1);
        name[sizeof(name) - 1] = 0;
        if (strncmp(name, "ExamHelper", 10) != 0) continue;
        char a1[64];
        eh_proc_arg1(pid, a1, sizeof(a1));
        if (strcmp(a1, wanted) == 0) {
            if (kill(pid, SIGKILL) == 0) {
                killed++;
                eh_log(@"kill root %s instance pid=%d", wanted, (int)pid);
            }
        }
    }
    free(procs);
    return killed;
}

/// 杀掉 HUD（若自己不是 root，kill 会失败，需要先 spawn 一个 root 的 -exit 进程来做）
void eh_exit_hud(void) {
    pid_t pid = eh_pid_from_file();
    BOOL killedPid = NO;
    if (pid > 0) {
        if (kill(pid, SIGKILL) == 0) {
            killedPid = YES;
        } else {
            eh_log(@"exit_hud: kill(pid=%d) errno=%d", (int)pid, errno);
        }
    }
    int k = eh_kill_other_root_instances();
    // 再扫一遍：防止 watchdog 刚好在两次枚举之间又拉起一个 HUD
    usleep(180 * 1000);
    k += eh_kill_other_root_instances();
    BOOL dead = killedPid || k > 0 || pid <= 0 || !eh_pid_alive(pid) || getuid() == 0;
    if (dead) {
        pid_t now = eh_pid_from_file();
        if (now == pid || now <= 0) unlink([kEHPidPath UTF8String]);
    }
    unlink([kEHWatchPidPath UTF8String]);
    eh_log(@"exit_hud done: pid=%d killedPid=%d killedRoot=%d dead=%d uid=%d", (int)pid, killedPid, k, dead, (int)getuid());
}

static int eh_spawn_self(NSString *arg, BOOL pgroup, pid_t *outPid) {
    if (outPid) *outPid = 0;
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
    if (rc != 0) {
        eh_log(@"posix_spawn(%@) failed rc=%d", arg, rc);
        return -rc;
    }
    if (outPid) *outPid = pid;
    if (pgroup) {
        int st = 0;
        waitpid(pid, &st, WNOHANG);
    }
    return 0;
}

/// 等待子进程退出（最多 maxMs 毫秒）
static void eh_wait_child(pid_t pid, int maxMs) {
    if (pid <= 0) return;
    for (int waited = 0; waited < maxMs; waited += 50) {
        int st = 0;
        pid_t r = waitpid(pid, &st, WNOHANG);
        if (r == pid || r < 0) return;
        usleep(50 * 1000);
    }
}

// MARK: - HUD 守护进程（-watch）
// 纯 Foundation 循环，不初始化 UIKit，不会被前后台挂起；负责：
//   1) 轮询 hud.pid，HUD 进程没了就重新拉起
//   2) 轮询 HUD 写的心跳 hud.beat，进程还在但心跳停摆（被系统挂起/冻结）→ 杀掉重启
//   3) 连续秒退时冷却，防止崩溃循环
void eh_run_watchdog(void) {
    @autoreleasepool {
        [[NSFileManager defaultManager] createDirectoryAtPath:kEHDir
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *myPid = [NSString stringWithFormat:@"%d", (int)getpid()];
        [myPid writeToFile:kEHWatchPidPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        chown(kEHWatchPidPath.UTF8String, 501, 501);
        chmod(kEHWatchPidPath.UTF8String, 0644);
        eh_log(@"===== watchdog start pid=%d uid=%d =====", (int)getpid(), (int)getuid());
        eh_harden_process("watchdog");

        // 清理旧实例：只允许一个守护进程 + 一个 HUD
        int oldWatch = eh_kill_root_instances_with_arg("-watch");
        int oldHud = eh_kill_root_instances_with_arg("-hud");
        if (oldWatch > 0 || oldHud > 0) {
            eh_log(@"watchdog: 启动清理，旧守护=%d 旧HUD=%d", oldWatch, oldHud);
            usleep(200 * 1000);
        }
        unlink([kEHPidPath UTF8String]);
        unlink([kEHBeatPath UTF8String]);

        time_t spawnTime = 0;
        BOOL started = NO;
        int quickDeaths = 0;
        int staleHits = 0;
        const long kBeatStaleSec = 12;
        const int kGraceSec = 12;
        const int kQuickDeathSec = 4;

        while (1) {
            @autoreleasepool {
                // 回收自己拉起的 HUD 子进程
                int st = 0;
                pid_t r;
                while ((r = waitpid(-1, &st, WNOHANG)) > 0) {
                    eh_log(@"watchdog: 回收子进程 pid=%d status=0x%x", (int)r, st);
                }

                pid_t hp = eh_pid_from_file();
                BOOL alive = (hp > 0) && eh_pid_alive(hp);
                long now = (long)time(NULL);

                if (alive) {
                    BOOL inGrace = started && (now - (long)spawnTime) < kGraceSec;
                    if (!inGrace) {
                        long beat = eh_read_heartbeat();
                        long age = (beat > 0) ? (now - beat) : 9999;
                        if (age > kBeatStaleSec) {
                            // 连续两次读到停摆才动手，单次读失败（文件正在替换等）不算数
                            staleHits++;
                            eh_log(@"watchdog: HUD(pid=%d) 心跳异常 age=%ld beat=%ld（第 %d/2 次确认）",
                                   (int)hp, age, beat, staleHits);
                            if (staleHits >= 2) {
                                eh_log(@"watchdog: HUD(pid=%d) 确认被系统挂起/冻结，杀掉重启", (int)hp);
                                kill(hp, SIGKILL);
                                staleHits = 0;
                                usleep(300 * 1000);
                                // 回收被杀的子进程
                                while (waitpid(-1, &st, WNOHANG) > 0) {}
                                alive = NO;
                            }
                        } else if (staleHits > 0) {
                            eh_log(@"watchdog: 心跳恢复 beat=%ld，撤销重启", beat);
                            staleHits = 0;
                        }
                    }
                } else {
                    staleHits = 0;
                }

                if (!alive) {
                    if (started) {
                        long lived = now - (long)spawnTime;
                        if (lived < kQuickDeathSec) {
                            quickDeaths++;
                            eh_log(@"watchdog: HUD 启动后 %lds 就退出（连续第 %d 次）", lived, quickDeaths);
                        } else {
                            quickDeaths = 0;
                            eh_log(@"watchdog: HUD 进程已不在（存活约 %lds 后退出）", lived);
                        }
                    }
                    if (quickDeaths >= 4) {
                        eh_log(@"watchdog: 连续快速失败，冷却 10 秒再试");
                        sleep(10);
                        quickDeaths = 0;
                    }
                    eh_log(@"watchdog: 拉起 HUD");
                    spawnTime = time(NULL);
                    started = YES;
                    int rc = eh_spawn_self(@"-hud", YES, NULL);
                    eh_log(@"watchdog: spawn -hud rc=%d", rc);
                }
            }
            usleep(1000 * 1000);
        }
    }
}

/// 返回 0 成功；非 0 表示失败（普通沙盒安装下一般返回负值）
int eh_set_hud_enabled(int enabled) {
    eh_log(@"set_hud_enabled(%d) caller pid=%d uid=%d", enabled, (int)getpid(), (int)getuid());
    if (!enabled) {
        pid_t ex = 0;
        eh_spawn_self(@"-exit", NO, &ex);
        eh_wait_child(ex, 2000);
        // 兜底：如果同 uid（普通安装）能直接杀就再试一次
        if (eh_is_hud_running()) usleep(150 * 1000);
        eh_log(@"set_hud_enabled(0) done: running=%d", eh_is_hud_running());
        return 0;
    }

    // 先把旧实例彻底清掉再起新的：spawn 一个 root 的 -exit 进程并等它真正退出，
    // 避免旧 -exit 迟到把新 HUD 的 pid 文件删掉、或把刚起的新 HUD 误杀。
    pid_t ex = 0;
    int rce = eh_spawn_self(@"-exit", NO, &ex);
    if (rce == 0) {
        eh_wait_child(ex, 2500);
    } else {
        eh_log(@"set_hud_enabled(1): spawn -exit failed rc=%d（普通安装无 root 权限）", rce);
    }
    // 再等一下 pid 文件消失（-exit 退出前已 unlink）
    for (int i = 0; i < 10 && eh_is_hud_running(); i++) usleep(50 * 1000);

    // 拉起守护进程，由它启动并保活 HUD（HUD 被挂起/杀掉后自动重建）
    unlink([kEHBeatPath UTF8String]);
    int rc = eh_spawn_self(@"-watch", YES, NULL);
    eh_log(@"set_hud_enabled(1) spawn -watch rc=%d", rc);
    return rc;
}

extern void eh_start_touch_monitor(void);

// MARK: - 进程加固（照 TrollSpeed 的做法：memorystatus_control 绕过 jetsam / 冻结）

typedef struct { int32_t priority; uint64_t user_data; } eh_msp_props_t;

/// 当前进程物理内存占用（MB），用于观察 HUD 是否在被内存压力追着打
double eh_footprint_mb(void) {
    struct task_vm_info info;
    mach_msg_type_number_t cnt = TASK_VM_INFO_COUNT;
    kern_return_t kr = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &cnt);
    if (kr != KERN_SUCCESS) return -1.0;
    return (double)info.phys_footprint / (1024.0 * 1024.0);
}

/// 把自己设为 jetsam 关键进程：CRITICAL 优先级、水位拉满、不托管、不可冻结、不计脏页。
/// 权限来自 entitlements 的 com.apple.private.kernel.jetsam / memorystatus。
/// 每一步都单独记 rc，哪一步没被内核接受一眼能看出来。
static void eh_harden_process(const char *who) {
    pid_t me = getpid();
    eh_msp_props_t props = { 19, 0 }; // JETSAM_PRIORITY_CRITICAL = 19
    errno = 0;
    int r1 = memorystatus_control(2, me, 0, &props, sizeof(props));          // SET_PRIORITY_PROPERTIES
    int e1 = errno;
    errno = 0;
    int r2 = memorystatus_control(5, me, (uint32_t)-1, NULL, 0);             // SET_JETSAM_HIGH_WATER_MARK(-1)
    int e2 = errno;
    errno = 0;
    int r3 = memorystatus_control(6, me, 0, NULL, 0);                        // SET_JETSAM_TASK_LIMIT(0)
    int e3 = errno;
    errno = 0;
    int r4 = memorystatus_control(16, me, 0, NULL, 0);                       // SET_PROCESS_IS_MANAGED(0)
    int e4 = errno;
    errno = 0;
    int r5 = memorystatus_control(18, me, 0, NULL, 0);                       // SET_PROCESS_IS_FREEZABLE(0)
    int e5 = errno;
    errno = 0;
    int (*track_dirty)(pid_t, uint64_t) = (int (*)(pid_t, uint64_t))dlsym(RTLD_DEFAULT, "proc_track_dirty");
    int r6 = track_dirty ? track_dirty(me, 0) : -999;
    int e6 = errno;
    setpriority(PRIO_PROCESS, 0, -20);
    eh_log(@"harden[%s] pid=%d prio=%d/%d hwm=%d/%d limit=%d/%d managed=%d/%d freezable=%d/%d dirty=%d/%d footprint=%.1fMB",
           who, (int)me, r1, e1, r2, e2, r3, e3, r4, e4, r5, e5, r6, e6, eh_footprint_mb());
}

// MARK: - 截屏

static void *eh_find_symbol(const char *name, const char * const *paths, int pathCount) {
    void *sym = dlsym(RTLD_DEFAULT, name);
    if (sym) return sym;
    for (int i = 0; i < pathCount; i++) {
        void *h = dlopen(paths[i], RTLD_LAZY);
        if (!h) continue;
        sym = dlsym(h, name);
        if (sym) return sym;
    }
    return NULL;
}

static const char * const kEHUIKitPaths[] = {
    "/System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore",
    "/System/Library/Frameworks/UIKit.framework/UIKit",
};

static const char * const kEHQuartzCorePaths[] = {
    "/System/Library/Frameworks/QuartzCore.framework/QuartzCore",
    "/System/Library/PrivateFrameworks/QuartzCore.framework/QuartzCore",
    "/System/Library/PrivateFrameworks/CoreAnimation.framework/CoreAnimation",
};

// MARK: - 截屏 (symbol lookup)

// ---- IOSurface -> UIImage ----

static UIImage *eh_image_from_surface(IOSurfaceRef surface) {
    if (!surface) return nil;
    static CGImageRef (*cgFn)(void *) = NULL;
    static BOOL triedCG = NO;
    if (!triedCG) {
        triedCG = YES;
        cgFn = (CGImageRef (*)(void *))eh_find_symbol("UICreateCGImageFromIOSurface", kEHUIKitPaths, 2);
        eh_log(@"[capture] UICreateCGImageFromIOSurface %@", cgFn ? @"found" : @"missing");
    }
    if (cgFn) {
        @try {
            CGImageRef cg = cgFn((void *)surface);
            if (cg) {
                UIImage *img = [UIImage imageWithCGImage:cg];
                CGImageRelease(cg);
                if (img) return img;
            }
        } @catch (NSException *e) {
            eh_log(@"[capture] UICreateCGImageFromIOSurface exception: %@", e.reason);
        }
    }
    // 手动按 BGRA 拷出像素（surface 由我们自己按 BGRA 创建）
    @try {
        if (IOSurfaceLock(surface, kIOSurfaceLockReadOnly, NULL) != 0) {
            eh_log(@"[capture] IOSurfaceLock failed");
            return nil;
        }
        size_t w = IOSurfaceGetWidth(surface);
        size_t h = IOSurfaceGetHeight(surface);
        size_t bpr = IOSurfaceGetBytesPerRow(surface);
        const uint8_t *base = (const uint8_t *)IOSurfaceGetBaseAddress(surface);
        size_t rowBytes = w * 4;
        if (!base || w < 16 || h < 16 || bpr < rowBytes) {
            IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL);
            eh_log(@"[capture] surface bad geometry %zux%zu bpr=%zu", w, h, bpr);
            return nil;
        }
        NSMutableData *data = [NSMutableData dataWithLength:rowBytes * h];
        uint8_t *dst = (uint8_t *)data.mutableBytes;
        for (size_t y = 0; y < h; y++) {
            memcpy(dst + y * rowBytes, base + y * bpr, rowBytes);
        }
        IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL);
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(dst, w, h, 8, rowBytes, cs,
                                                 kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        CGColorSpaceRelease(cs);
        if (!ctx) return nil;
        CGImageRef cg = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
        if (!cg) return nil;
        UIImage *img = [UIImage imageWithCGImage:cg];
        CGImageRelease(cg);
        return img;
    } @catch (NSException *e) {
        eh_log(@"[capture] manual surface copy exception: %@", e.reason);
        return nil;
    }
}

// ---- 1) CARenderServer：让合成器把整屏渲染进我们自己的 IOSurface，不受进程前后台状态限制 ----

// 真机上按 4 个参数调 RenderDisplay('CLCD') 虽返回 0 但 surface 全黑，而老实现（k06a/UIView-FastScreenshot、
// RecordMyScreen）都是 5 个参数：RenderDisplay(0, "LCD", surface, 0, 0)。ARM64 下多传一个 0 无副作用，
// 所以统一按 5 参调用，并对 (port=serverPort / 0) × 显示名 逐一探测，谁真写出像素用谁。
typedef kern_return_t (*EHCARSRenderFn)(mach_port_t, CFStringRef, IOSurfaceRef, int, int);
typedef IOSurfaceRef (*EHCARSCaptureFn)(mach_port_t, CFStringRef, int);
typedef mach_port_t (*EHCARSGetPortFn)(uint32_t);
typedef mach_port_t (*EHCARSGetAnyPortFn)(void);
typedef CFArrayRef (*EHCARSCopyDisplayListFn)(void);

static BOOL gCARSInited = NO;
static BOOL gCARSOK = NO;
static EHCARSRenderFn gCARSRender = NULL;
static EHCARSCaptureFn gCARSCapture = NULL;
static mach_port_t gCARSPort = 0;
static mach_port_t gCARSActivePort = 0;
static IOSurfaceRef gCARSSurface = NULL;
static CVPixelBufferRef gCARSPixelBuffer = NULL;
static NSString *gCARSDisplay = nil;
static int gCARSMode = 0; // 1=RenderDisplay 2=CaptureDisplay

/// 造一块 BGRA 的 IOSurface。两条路：
/// ① IOSurfaceCreate（需要 IOKit 白名单里有 IOSurfaceRootUserClient）
/// ② CVPixelBufferCreate + kCVPixelBufferIOSurfacePropertiesKey（CoreVideo 内部建 surface，普通 App 权限即可）
static IOSurfaceRef eh_make_bgra_surface(size_t w, size_t h) {
    CFMutableDictionaryRef props = CFDictionaryCreateMutable(kCFAllocatorDefault, 0,
                                                             &kCFTypeDictionaryKeyCallBacks,
                                                             &kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(props, kIOSurfaceWidth, (__bridge CFNumberRef)@(w));
    CFDictionarySetValue(props, kIOSurfaceHeight, (__bridge CFNumberRef)@(h));
    CFDictionarySetValue(props, kIOSurfacePixelFormat, (__bridge CFNumberRef)@(0x42475241)); // 'BGRA'
    CFDictionarySetValue(props, kIOSurfaceBytesPerElement, (__bridge CFNumberRef)@(4));
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CFDictionarySetValue(props, kIOSurfaceIsGlobal, kCFBooleanTrue);
#pragma clang diagnostic pop
    IOSurfaceRef s = IOSurfaceCreate(props);
    CFRelease(props);
    if (s) {
        eh_log(@"[capture] IOSurfaceCreate ok id=%u %zux%zu bpr=%zu",
               (unsigned)IOSurfaceGetID(s), w, h, IOSurfaceGetBytesPerRow(s));
        return s;
    }
    eh_log(@"[capture] IOSurfaceCreate nil，改走 CVPixelBufferCreate");
    NSDictionary *attrs = @{
        (__bridge NSString *)kCVPixelBufferWidthKey: @(w),
        (__bridge NSString *)kCVPixelBufferHeightKey: @(h),
        (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{},
    };
    CVReturn cvr = CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA,
                                       (__bridge CFDictionaryRef)attrs, &gCARSPixelBuffer);
    if (cvr != kCVReturnSuccess || !gCARSPixelBuffer) {
        eh_log(@"[capture] CVPixelBufferCreate failed cvr=%d", (int)cvr);
        return NULL;
    }
    IOSurfaceRef ps = CVPixelBufferGetIOSurface(gCARSPixelBuffer);
    if (!ps) {
        eh_log(@"[capture] CVPixelBufferGetIOSurface nil");
        return NULL;
    }
    IOSurfaceSetValue(ps, kIOSurfaceIsGlobal, kCFBooleanTrue); // 返回 void，设不上也不会炸，render server 能不能查到看真机日志
    eh_log(@"[capture] CVPixelBuffer surface id=%u %zux%zu bpr=%zu",
           (unsigned)IOSurfaceGetID(ps), IOSurfaceGetWidth(ps), IOSurfaceGetHeight(ps),
           IOSurfaceGetBytesPerRow(ps));
    return ps;
}

/// 抽 16x16 个点统计“非黑像素”个数（r+g+b>24），用来判断 surface 里到底有没有画面
static int eh_surface_nonblack(IOSurfaceRef s) {
    if (!s) return 0;
    int nonblack = 0;
    if (IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL) != 0) return 0;
    size_t w = IOSurfaceGetWidth(s), h = IOSurfaceGetHeight(s), bpr = IOSurfaceGetBytesPerRow(s);
    const uint8_t *base = (const uint8_t *)IOSurfaceGetBaseAddress(s);
    if (base && w > 8 && h > 8 && bpr >= w * 4) {
        for (int gy = 0; gy < 16; gy++) {
            for (int gx = 0; gx < 16; gx++) {
                size_t x = (size_t)(((double)gx + 0.5) * (double)w / 16.0);
                size_t y = (size_t)(((double)gy + 0.5) * (double)h / 16.0);
                const uint8_t *p = base + y * bpr + x * 4;
                if ((int)p[0] + (int)p[1] + (int)p[2] > 24) nonblack++;
            }
        }
    }
    IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
    return nonblack;
}

/// 等 surface 出现像素（写进 surface 可能是异步/下一帧才落地）。
/// 返回耗时毫秒；超时仍全黑返回 -1。
static int eh_wait_surface_content(IOSurfaceRef s, int maxMs) {
    int waited = 0;
    while (waited <= maxMs) {
        int nb = eh_surface_nonblack(s);
        if (nb >= 4) return waited;
        usleep(10 * 1000);
        waited += 10;
    }
    return -1;
}

static void eh_cars_init(void) {
    if (gCARSInited) return;
    gCARSInited = YES;
    gCARSRender = (EHCARSRenderFn)eh_find_symbol("CARenderServerRenderDisplay", kEHQuartzCorePaths, 3);
    gCARSCapture = (EHCARSCaptureFn)eh_find_symbol("CARenderServerCaptureDisplay", kEHQuartzCorePaths, 3);
    EHCARSGetPortFn getPort = (EHCARSGetPortFn)eh_find_symbol("CARenderServerGetServerPort", kEHQuartzCorePaths, 3);
    EHCARSGetAnyPortFn getAny = (EHCARSGetAnyPortFn)eh_find_symbol("CARenderServerGetPort", kEHQuartzCorePaths, 3);
    EHCARSCopyDisplayListFn copyList = (EHCARSCopyDisplayListFn)eh_find_symbol("CARenderServerCopyDisplayList", kEHQuartzCorePaths, 3);
    if (getPort) gCARSPort = getPort(0);
    else if (getAny) gCARSPort = getAny();
    eh_log(@"[capture] CARenderServer render=%d capture=%d port=0x%x list=%d",
           gCARSRender != NULL, gCARSCapture != NULL, (unsigned)gCARSPort, copyList != NULL);
    if (!gCARSRender && !gCARSCapture) return;

    NSMutableArray<NSString *> *names = [NSMutableArray array];
    if (copyList) {
        @try {
            CFArrayRef arr = copyList();
            if (arr) {
                NSMutableArray<NSString *> *got = [NSMutableArray array];
                CFIndex cnt = CFArrayGetCount(arr);
                for (CFIndex i = 0; i < cnt && i < 8; i++) {
                    const void *v = CFArrayGetValueAtIndex(arr, i);
                    if (v && CFGetTypeID(v) == CFStringGetTypeID()) {
                        [got addObject:[NSString stringWithFormat:@"%@", (__bridge NSString *)v]];
                    }
                }
                CFRelease(arr);
                eh_log(@"[capture] displayList=%@", got);
                [names addObjectsFromArray:got];
            }
        } @catch (NSException *e) {
            eh_log(@"[capture] displayList exception: %@", e.reason);
        }
    }
    for (NSString *n in @[@"LCD", @"CLCD", @"lcd"]) {
        if (![names containsObject:n]) [names addObject:n];
    }

    CGRect nb = [UIScreen mainScreen].nativeBounds;
    size_t w = (size_t)nb.size.width, h = (size_t)nb.size.height;
    if (w < 16 || h < 16) { w = 1170; h = 2532; }

    if (gCARSRender) {
        if (!gCARSSurface) gCARSSurface = eh_make_bgra_surface(w, h);
        if (gCARSSurface) {
            mach_port_t ports[2] = { gCARSPort, 0 };
            for (int pi = 0; pi < 2; pi++) {
                for (NSString *name in names) {
                    kern_return_t kr = gCARSRender(ports[pi], (__bridge CFStringRef)name, gCARSSurface, 0, 0);
                    int waited = -1;
                    if (kr == KERN_SUCCESS) {
                        waited = eh_wait_surface_content(gCARSSurface, 250);
                    }
                    eh_log(@"[capture] RenderDisplay port=0x%x '%s' kr=0x%x content=%d",
                           (unsigned)ports[pi], name.UTF8String, (unsigned)kr, waited);
                    if (waited >= 0) {
                        eh_log(@"[capture] RenderDisplay 命中：port=0x%x display='%s'，像素在 %dms 后出现",
                               (unsigned)ports[pi], name.UTF8String, waited);
                        gCARSActivePort = ports[pi];
                        gCARSDisplay = [name copy];
                        gCARSMode = 1;
                        gCARSOK = YES;
                        return;
                    }
                }
            }
        }
    }
    if (gCARSCapture && gCARSPort != 0) {
        for (NSString *name in names) {
            IOSurfaceRef s = gCARSCapture(gCARSPort, (__bridge CFStringRef)name, 0);
            int nb = s ? eh_surface_nonblack(s) : 0;
            eh_log(@"[capture] CaptureDisplay('%s') -> %@ nonblack=%d", name.UTF8String, s ? @"surface" : @"nil", nb);
            if (s) {
                if (nb >= 4) {
                    CFRelease(s);
                    gCARSActivePort = gCARSPort;
                    gCARSDisplay = [name copy];
                    gCARSMode = 2;
                    gCARSOK = YES;
                    return;
                }
                CFRelease(s);
            }
        }
    }
    eh_log(@"[capture] CARenderServer 探测全部失败");
}

/// 诊断：抽 32x32 个点看抓到的 surface 到底是不是黑的（mean/min/max/nonblack），
/// 同时把首帧另存一份 JPEG 到共享目录，方便在「文件」App 里直接看画面。
static void eh_diag_surface(IOSurfaceRef s, const char *tag) {
    if (!s) return;
    @try {
        if (IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL) != 0) {
            eh_log(@"[diag] %s lock failed", tag);
            return;
        }
        size_t w = IOSurfaceGetWidth(s), h = IOSurfaceGetHeight(s), bpr = IOSurfaceGetBytesPerRow(s);
        const uint8_t *base = (const uint8_t *)IOSurfaceGetBaseAddress(s);
        if (base && w > 8 && h > 8 && bpr >= w * 4) {
            unsigned long long sum = 0, nonblack = 0, n = 0;
            int mn = 255, mx = 0;
            uint32_t centerPx = 0;
            int cr = 0, cg = 0, cb = 0, ca = 0;
            for (int gy = 0; gy < 32; gy++) {
                for (int gx = 0; gx < 32; gx++) {
                    size_t x = (size_t)(((double)gx + 0.5) * (double)w / 32.0);
                    size_t y = (size_t)(((double)gy + 0.5) * (double)h / 32.0);
                    const uint8_t *p = base + y * bpr + x * 4;
                    int b = p[0], g = p[1], r = p[2], a = p[3];
                    int lum = (r * 30 + g * 59 + b * 11) / 100;
                    sum += (unsigned long long)lum;
                    if (lum < mn) mn = lum;
                    if (lum > mx) mx = lum;
                    if (r + g + b > 24) nonblack++;
                    n++;
                    if (gx == 16 && gy == 16) {
                        cr = r; cg = g; cb = b; ca = a;
                        memcpy(&centerPx, p, 4);
                    }
                }
            }
            eh_log(@"[diag] surface(%s) %zux%zu bpr=%zu lum mean=%.1f min=%d max=%d nonblack=%llu/%llu center rgba=%d,%d,%d,%d raw=0x%08x",
                   tag, w, h, bpr, n ? (double)sum / (double)n : 0.0, mn, mx, nonblack, n,
                   cr, cg, cb, ca, centerPx);
        } else {
            eh_log(@"[diag] %s bad geometry %zux%zu bpr=%zu base=%d", tag, w, h, bpr, base != NULL);
        }
        IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
    } @catch (NSException *e) {
        eh_log(@"[diag] surface stats exception: %@", e.reason);
    }
}

static void eh_diag_save_capture(UIImage *img) {
    if (!img) return;
    @try {
        NSData *jpg = UIImageJPEGRepresentation(img, 0.6);
        if (!jpg) {
            eh_log(@"[diag] JPEG encode failed");
            return;
        }
        NSString *p = @"/var/mobile/Library/Caches/com.amcc.examhelper.ios/capture_last.jpg";
        if ([jpg writeToFile:p atomically:YES]) {
            chmod(p.UTF8String, 0666);
            if (getuid() == 0) chown(p.UTF8String, 501, 501);
            eh_log(@"[diag] saved capture_last.jpg %lu bytes", (unsigned long)jpg.length);
        } else {
            eh_log(@"[diag] write capture_last.jpg failed errno=%d", errno);
        }
    } @catch (NSException *e) {
        eh_log(@"[diag] save capture exception: %@", e.reason);
    }
}

static UIImage *eh_capture_carserver(void) {
    eh_cars_init();
    if (!gCARSOK || !gCARSDisplay) return nil;
    CFStringRef cf = (__bridge CFStringRef)gCARSDisplay;
    if (gCARSMode == 1 && gCARSRender && gCARSSurface) {
        kern_return_t kr = gCARSRender(gCARSActivePort, cf, gCARSSurface, 0, 0);
        if (kr != KERN_SUCCESS) {
            eh_log(@"[capture] RenderDisplay failed kr=0x%x", (unsigned)kr);
            return nil;
        }
        int waited = eh_wait_surface_content(gCARSSurface, 300);
        if (waited < 0) {
            // 返回 0 但 surface 仍全黑：当失败处理，别再拿黑图去 OCR 浪费一次 AI 调用
            eh_log(@"[capture] RenderDisplay 返回成功但 300ms 内 surface 仍全黑，判定抓屏失败");
            return nil;
        }
        eh_log(@"[capture] surface 有内容，等待 %dms", waited);
        eh_diag_surface(gCARSSurface, gCARSDisplay.UTF8String);
        UIImage *img = eh_image_from_surface(gCARSSurface);
        if (img) {
            eh_log(@"[capture] carserver ok %@", NSStringFromCGSize(img.size));
            eh_diag_save_capture(img);
        }
        return img;
    }
    if (gCARSMode == 2 && gCARSCapture) {
        IOSurfaceRef s = gCARSCapture(gCARSActivePort, cf, 0);
        if (!s) return nil;
        int nb = eh_surface_nonblack(s);
        UIImage *img = nil;
        if (nb >= 4) img = eh_image_from_surface(s);
        CFRelease(s);
        if (img) eh_log(@"[capture] carserver(capture) ok %@ nonblack=%d", NSStringFromCGSize(img.size), nb);
        return img;
    }
    return nil;
}

/// 2) _UICreateScreenUIImage()：前台进程内可用；后台调用会抛 ObjC 异常导致 SIGABRT，必须限状态 + try/catch
static UIImage *eh_capture_create_uiimage(void) {
    typedef UIImage *(*Fn)(void);
    static Fn fn = NULL;
    static BOOL tried = NO;
    if (!tried) {
        tried = YES;
        fn = (Fn)eh_find_symbol("_UICreateScreenUIImage", kEHUIKitPaths, 2);
        eh_log(@"[capture] _UICreateScreenUIImage %@", fn ? @"found" : @"missing");
    }
    if (!fn) return nil;
    UIApplicationState st = [UIApplication sharedApplication].applicationState;
    if (st == UIApplicationStateBackground) {
        eh_log(@"[capture] skip _UICreateScreenUIImage: app in background");
        return nil;
    }
    @try {
        UIImage *img = fn();
        if (img) {
            eh_log(@"[capture] _UICreateScreenUIImage ok size=%@ scale=%.1f", NSStringFromCGSize(img.size), img.scale);
        } else {
            eh_log(@"[capture] _UICreateScreenUIImage returned nil");
        }
        return img;
    } @catch (NSException *e) {
        eh_log(@"[capture] _UICreateScreenUIImage exception: %@: %@", e.name, e.reason);
        return nil;
    }
}

/// 3) 老的 UIGetScreenImage()：arm64 上基本已不存在，留作兜底
static UIImage *eh_capture_legacy_uiimage(void) {
    typedef CGImageRef (*Fn)(void);
    static Fn fn = NULL;
    static BOOL tried = NO;
    if (!tried) {
        tried = YES;
        fn = (Fn)eh_find_symbol("UIGetScreenImage", kEHUIKitPaths, 2);
        eh_log(@"[capture] UIGetScreenImage %@", fn ? @"found" : @"missing");
    }
    if (!fn) return nil;
    @try {
        CGImageRef cg = fn();
        if (!cg) return nil;
        UIImage *img = [UIImage imageWithCGImage:cg];
        CGImageRelease(cg);
        eh_log(@"[capture] UIGetScreenImage ok size=%@", NSStringFromCGSize(img.size));
        return img;
    } @catch (NSException *e) {
        eh_log(@"[capture] UIGetScreenImage exception: %@", e.reason);
        return nil;
    }
}

/// 4) +[UIWindow createScreenIOSurface] + UICreateCGImageFromIOSurface（同样受后台状态限制）
static UIImage *eh_capture_iosurface_old(void) {
    Class winCls = NSClassFromString(@"UIWindow");
    SEL sel = NSSelectorFromString(@"createScreenIOSurface");
    if (!winCls || ![winCls respondsToSelector:sel]) return nil;
    @try {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        id surf = [winCls performSelector:sel];
#pragma clang diagnostic pop
        if (!surf) return nil;
        UIImage *img = eh_image_from_surface((__bridge IOSurfaceRef)surf);
        if (img) eh_log(@"[capture] createScreenIOSurface ok size=%@", NSStringFromCGSize(img.size));
        return img;
    } @catch (NSException *e) {
        eh_log(@"[capture] createScreenIOSurface exception: %@", e.reason);
        return nil;
    }
}

UIImage * _Nullable eh_capture_screen_image(void) {
    UIImage *img = eh_capture_carserver();
    if (img) return img;
    img = eh_capture_create_uiimage();
    if (img) return img;
    img = eh_capture_legacy_uiimage();
    if (img) return img;
    img = eh_capture_iosurface_old();
    if (img) return img;
    eh_log(@"[capture] all strategies failed");
    return nil;
}

// ===== 系统级截屏：注入「音量上 + 电源」组合键，让 SpringBoard 自己走系统截屏 =====
// SBScreenShotter 只在 SpringBoard 进程里存在，我们调不到；
// 但系统截屏的入口就是硬件组合键，用 HID 事件系统把这一下按键“按”出来即可，
// 截图会落到 DCIM，HUD 的 DCIM 监听随后接手识别。
typedef struct __IOHIDEventSystemClient *EHHIDClientRef;
typedef struct __IOHIDEvent *EHHIDEventRef;
extern EHHIDClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern EHHIDEventRef IOHIDEventCreateKeyboardEvent(CFAllocatorRef allocator, uint64_t timeStamp, uint32_t usagePage, uint32_t usage, Boolean down);
extern void IOHIDEventSystemClientDispatchEvent(EHHIDClientRef client, EHHIDEventRef event);

static EHHIDClientRef eh_hid_dispatch_client(void) {
    static EHHIDClientRef c = NULL;
    static BOOL tried = NO;
    if (tried) return c;
    tried = YES;
    // 优先用 Admin 型客户端（允许向系统派发事件），拿不到再退回普通客户端
    typedef EHHIDClientRef (*CreateWithTypeFn)(CFAllocatorRef, int, dispatch_queue_t);
    CreateWithTypeFn f = (CreateWithTypeFn)dlsym(RTLD_DEFAULT, "IOHIDEventSystemClientCreateWithType");
    if (f) c = f(kCFAllocatorDefault, 1, NULL);
    eh_log(@"[sysshot] client withType=%p client=%p", f, c);
    if (!c) c = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!c) eh_log(@"[sysshot] 拿不到 HID 客户端");
    return c;
}

static void eh_hid_key(EHHIDClientRef c, uint32_t usage, BOOL down) {
    // usagePage 0x0C = Consumer：0xE9 音量上，0x30 电源键
    EHHIDEventRef ev = IOHIDEventCreateKeyboardEvent(kCFAllocatorDefault, 0, 0x0C, usage, down);
    if (!ev) {
        eh_log(@"[sysshot] 创建按键事件失败 usage=0x%x down=%d", usage, (int)down);
        return;
    }
    IOHIDEventSystemClientDispatchEvent(c, ev);
    CFRelease(ev);
}

int eh_trigger_system_screenshot(void) {
    struct utsname u;
    NSString *model = (uname(&u) == 0) ? [NSString stringWithUTF8String:u.machine] : @"?";
    EHHIDClientRef c = eh_hid_dispatch_client();
    if (!c) return 0;
    eh_log(@"[sysshot] 注入组合键 音量上+电源 model=%@", model);
    eh_hid_key(c, 0xE9, YES);              // 音量上 按下
    usleep(60 * 1000);
    eh_hid_key(c, 0x30, YES);              // 电源 按下
    usleep(110 * 1000);
    eh_hid_key(c, 0x30, NO);               // 电源 松开
    usleep(40 * 1000);
    eh_hid_key(c, 0xE9, NO);               // 音量上 松开
    eh_log(@"[sysshot] 组合键已派发（音量上↓ 60ms → 电源↓ 110ms → 电源↑ → 音量上↑）");
    return 1;
}

// MARK: - HUD 入口

void eh_run_hud_main(int argc, char *argv[]) {
    @autoreleasepool {
        [[NSFileManager defaultManager] createDirectoryAtPath:kEHDir
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        eh_install_crash_handlers();
        // 保证只有一个 HUD：清掉其它残留的 -hud 实例（不动守护进程 -watch）
        int strayHud = eh_kill_root_instances_with_arg("-hud");
        if (strayHud > 0) eh_log(@"清理了 %d 个旧 HUD 实例", strayHud);
        eh_log(@"===== HUD main start pid=%d uid=%d iOS=%@ =====",
               (int)getpid(), (int)getuid(), [[UIDevice currentDevice] systemVersion]);

        NSString *pidStr = [NSString stringWithFormat:@"%d", getpid()];
        BOOL wrotePid = [pidStr writeToFile:kEHPidPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        chown([kEHPidPath UTF8String], 501, 501);
        chmod([kEHPidPath UTF8String], 0644);
        eh_write_heartbeat();
        eh_log(@"pid file written=%d path=%@", wrotePid, kEHPidPath);

        // 旧的写法 memorystatus_control(5, pid, 18) 是把水位标成 18MB（非致命上限），
        // 进程起步就十几 MB，等于自己把自己架在内存压力线上，这才是反复 didReceiveMemoryWarning 的来源。
        // 现在改由 eh_harden_process 统一设置：水位 -1、CRITICAL、不可冻结。
        eh_harden_process("hud");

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
        eh_log(@"HUDAppDelegate class=%@", delCls ? @"ok" : @"nil");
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

        SEL runSel = NSSelectorFromString(@"__completeAndRunAsPlugin");
        BOOL hasRun = [UIApplication.sharedApplication respondsToSelector:runSel];
        eh_log(@"__completeAndRunAsPlugin %@", hasRun ? @"calling" : @"missing");
        if (hasRun) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [UIApplication.sharedApplication performSelector:runSel];
#pragma clang diagnostic pop
        }
        eh_log(@"__completeAndRunAsPlugin returned");

        eh_start_touch_monitor();
        eh_log(@"touch monitor started");
        eh_fix_data_ownership();

        static int bootToken = 0;
        int nrc = notify_register_dispatch("SBSpringBoardDidLaunchNotification", &bootToken, dispatch_get_main_queue(), ^(int token) {
            notify_cancel(token);
            // SpringBoard 重启/解锁后旧 HUD 的窗口宿主关系失效，别等 watchdog 发现，自己重生一个。
            // 只有 watchdog 还在（说明用户确实把悬浮球开着）才重生；用户关掉的话就干净退出。
            BOOL keep = eh_is_watchdog_running() != 0;
            eh_log(@"SpringBoard did launch -> 清理自身 pid 并重生(keep=%d)", keep);
            unlink([kEHPidPath UTF8String]);
            if (keep) {
                pid_t np = 0;
                int rc = eh_spawn_self(@"-hud", YES, &np);
                eh_log(@"SpringBoard 重生 spawn -hud rc=%d pid=%d", rc, (int)np);
            }
            usleep(250 * 1000);
            exit(0);
        });
        eh_log(@"notify register rc=%d", nrc);

        CFRunLoopRun();
    }
}
