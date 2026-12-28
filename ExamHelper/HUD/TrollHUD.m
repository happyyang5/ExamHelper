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

static void eh_proc_arg1(pid_t pid, char *out, size_t outSize);

int eh_is_hud_running(void) {
    pid_t pid = eh_pid_from_file();
    if (pid <= 0) return 0;
    if (!eh_pid_alive(pid)) return 0;
    // 防 pid 复用：读得到 argv[1] 就必须是 "-hud"（读不到时按存活算）
    char a1[64];
    eh_proc_arg1(pid, a1, sizeof(a1));
    if (a1[0] != 0 && strcmp(a1, "-hud") != 0) return 0;
    return 1;
}

/// 守护进程是否在运行（它在的话，HUD 掉了由它负责拉起；主 App 仍会在 5 秒没恢复时强制复位）
int eh_is_watchdog_running(void) {
    NSString *s = [NSString stringWithContentsOfFile:kEHWatchPidPath encoding:NSUTF8StringEncoding error:nil];
    if (!s) return 0;
    pid_t pid = (pid_t)[s intValue];
    if (pid <= 0) return 0;
    if (!eh_pid_alive(pid)) return 0;
    char a1[64];
    eh_proc_arg1(pid, a1, sizeof(a1));
    if (a1[0] != 0 && strcmp(a1, "-watch") != 0) return 0;
    return 1;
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

static UIImage * __attribute__((unused)) eh_image_from_surface(IOSurfaceRef surface) {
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

// ---- 1) CARenderServerCaptureDisplay：直连合成器抓整屏（参考 witchan/ios-mcp 守护进程实现） ----
// 真机实测（2.1.3 日志）：RenderDisplay 4 参/5 参、port 0/serverPort、LCD/CLCD/lcd 全部 kr=0 但 surface 全黑，
// CopyDisplayList 也拿不到显示名 —— iOS 16.5.1 上非 SpringBoard 进程走 RenderDisplay 就是出黑图，整段删掉。
// 剩下没试过的是 CARenderServerCaptureDisplay(0, "LCD", NULL)：直接返回 CGImageRef（不用自己造 surface），
// 参数 (serverPort=0, 显示名, options=NULL)；ios-mcp 守护进程靠它截屏，这里照做并自检像素是不是黑的。

typedef CGImageRef (*EHCARSCaptureDisplayFn)(mach_port_t, CFStringRef, CFDictionaryRef);

/// 抽 32x32 个点统计 UIImage 里“非黑像素”个数（r+g+b>24），用来判断截出来的图是不是黑的
static int eh_image_nonblack(UIImage *img) {
    if (!img || !img.CGImage) return 0;
    unsigned char buf[32 * 32 * 4];
    memset(buf, 0, sizeof(buf));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, 32, 32, 8, 32 * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return 0;
    CGContextDrawImage(ctx, CGRectMake(0, 0, 32, 32), img.CGImage);
    CGContextRelease(ctx);
    int nb = 0;
    for (int i = 0; i < 32 * 32; i++) {
        int r = buf[i * 4], g = buf[i * 4 + 1], b = buf[i * 4 + 2];
        if (r + g + b > 24) nb++;
    }
    return nb;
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

static UIImage *eh_capture_capture_display(void) {
    static EHCARSCaptureDisplayFn fn = NULL;
    static BOOL tried = NO;
    if (!tried) {
        tried = YES;
        fn = (EHCARSCaptureDisplayFn)eh_find_symbol("CARenderServerCaptureDisplay", kEHQuartzCorePaths, 3);
        eh_log(@"[capture] CARenderServerCaptureDisplay %@", fn ? @"found" : @"missing");
    }
    if (!fn) return nil;
    for (NSString *name in @[@"LCD", @"Main", @"CLCD"]) {
        CGImageRef cg = NULL;
        @try {
            cg = fn(0, (__bridge CFStringRef)name, NULL);
        } @catch (NSException *e) {
            eh_log(@"[capture] CaptureDisplay(0,'%s') exception: %@: %@", name.UTF8String, e.name, e.reason);
            continue;
        }
        if (!cg) {
            eh_log(@"[capture] CaptureDisplay(0,'%s') -> nil", name.UTF8String);
            continue;
        }
        if (CFGetTypeID(cg) != CGImageGetTypeID()) {
            eh_log(@"[capture] CaptureDisplay(0,'%s') 返回的不是 CGImage type=%lu", name.UTF8String, (unsigned long)CFGetTypeID(cg));
            CFRelease(cg);
            continue;
        }
        size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
        UIImage *img = [UIImage imageWithCGImage:cg];
        int nb = eh_image_nonblack(img);
        eh_log(@"[capture] CaptureDisplay(0,'%s') -> CGImage %zux%zu nonblack=%d/1024", name.UTF8String, w, h, nb);
        CGImageRelease(cg);
        if (img && nb >= 8) {
            eh_log(@"[capture] CaptureDisplay 命中：display='%s' %zux%zu", name.UTF8String, w, h);
            eh_diag_save_capture(img);
            return img;
        }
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

UIImage * _Nullable eh_capture_screen_image(void) {
    UIImage *img = eh_capture_capture_display();
    if (img) return img;
    img = eh_capture_create_uiimage();
    if (img) return img;
    img = eh_capture_legacy_uiimage();
    if (img) return img;
    // createScreenIOSurface 拍的是本 App 自己的窗口（HUD 窗口透明 → 全黑），2.1.3 实测无用，已删
    eh_log(@"[capture] all strategies failed");
    return nil;
}

// ===== 2.1.9 探针：补齐 QuartzCore 权限后再测一次 CARenderServerRenderDisplay =====
// 依据 TrollVNC（jailbreak 长期在用的 src/ScreenCapturer.mm）：IOSurface 用 32 位 BGRA(0x42475241) + sRGB，
// 直接 CARenderServerRenderDisplay(0, "LCD", surface, 0, 0)，**渲染期间不能锁 surface（会挡住服务端写入）**。
// 我们 2.1.3 的旧探测没带 com.apple.QuartzCore.global-capture，且可能在渲染时加了锁，两条都可能是黑图原因。
// 本版只加权限、只记录结果，不动点球路径（仍是 HID 组合键）；确认有效再切换。

static const char * const kEHSecurityPaths[] = {
    "/System/Library/Frameworks/Security.framework/Security",
};

typedef void (*EHCARSDisplayFn)(kern_return_t, CFStringRef, IOSurfaceRef, int, int);

static void eh_probe_entitlements(void) {
    typedef const void *(*EHSecCreateFn)(CFAllocatorRef);
    typedef CFTypeRef (*EHSecCopyFn)(const void *, CFStringRef, CFErrorRef *);
    EHSecCreateFn mk = (EHSecCreateFn)eh_find_symbol("SecTaskCreateFromSelf", kEHSecurityPaths, 1);
    EHSecCopyFn cp = (EHSecCopyFn)eh_find_symbol("SecTaskCopyValueForEntitlement", kEHSecurityPaths, 1);
    if (!mk || !cp) {
        eh_log(@"[probe] SecTask 符号缺失 create=%s copy=%s", mk ? "ok" : "nil", cp ? "ok" : "nil");
        return;
    }
    const void *task = mk(kCFAllocatorDefault);
    if (!task) {
        eh_log(@"[probe] SecTaskCreateFromSelf -> null");
        return;
    }
    NSArray<NSString *> *keys = @[@"com.apple.QuartzCore.global-capture",
                                  @"com.apple.QuartzCore.secure-capture",
                                  @"com.apple.QuartzCore.system-layers",
                                  @"com.apple.private.IOSurface.protected-access"];
    NSMutableString *s = [NSMutableString string];
    for (NSString *k in keys) {
        CFTypeRef v = cp(task, (__bridge CFStringRef)k, NULL);
        NSString *shortK = [k stringByReplacingOccurrencesOfString:@"com.apple." withString:@""];
        [s appendFormat:@" %@=%@", shortK, v ? @"YES" : @"NO"];
        if (v) CFRelease(v);
    }
    CFRelease((CFTypeRef)task);
    eh_log(@"[probe] entitlements:%@", s);
}

static void eh_probe_render_display(void) {
    // 一次只探一次；若探针本身把 HUD 搞崩，10 分钟内不再重试，避免 watchdog 拉起后又撞上探针
    NSString *stamp = [kEHDir stringByAppendingPathComponent:@"probe_render.stamp"];
    struct stat pst;
    time_t now = time(NULL);
    if (stat(stamp.UTF8String, &pst) == 0 && now - pst.st_mtime >= 0 && now - pst.st_mtime < 600) {
        eh_log(@"[probe] skip（%lds 前刚探过）", (long)(now - pst.st_mtime));
        return;
    }
    [[NSString stringWithFormat:@"%ld", (long)now] writeToFile:stamp atomically:YES encoding:NSUTF8StringEncoding error:nil];

    @autoreleasepool {
        eh_probe_entitlements();

        EHCARSDisplayFn fn = (EHCARSDisplayFn)eh_find_symbol("CARenderServerRenderDisplay", kEHQuartzCorePaths, 3);
        eh_log(@"[probe] CARenderServerRenderDisplay %@", fn ? @"found" : @"missing");
        if (!fn) return;

        CGRect nBounds = [UIScreen mainScreen].nativeBounds;
        int w = (int)(nBounds.size.width + 0.5), h = (int)(nBounds.size.height + 0.5);
        if (w < 16 || h < 16) { w = 828; h = 1792; } // UIScreen 没就绪时按 XR 兜底
        int bpe = 4;
        int bpr = (bpe * w + 63) & ~63;
        size_t alloc = (size_t)bpr * (size_t)h;

        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        NSData *csData = nil;
        if (cs) {
            CFPropertyListRef pl = CGColorSpaceCopyPropertyList(cs);
            if (pl) csData = CFBridgingRelease(pl);
            CGColorSpaceRelease(cs);
        }
        NSMutableDictionary *props = [@{
            (id)kIOSurfaceWidth: @(w),
            (id)kIOSurfaceHeight: @(h),
            (id)kIOSurfaceBytesPerElement: @(bpe),
            (id)kIOSurfaceBytesPerRow: @(bpr),
            (id)kIOSurfaceAllocSize: @(alloc),
            (id)kIOSurfacePixelFormat: @((uint32_t)0x42475241), // 'BGRA'，与 TrollVNC 相同
        } mutableCopy];
        if (csData) props[@"IOSurfaceColorSpace"] = csData;

        IOSurfaceRef surf = IOSurfaceCreate((__bridge CFDictionaryRef)props);
        eh_log(@"[probe] IOSurfaceCreate %p %dx%d bpr=%d alloc=%zu", surf, w, h, bpr, alloc);
        if (!surf) {
            eh_log(@"[probe] ✗ IOSurfaceCreate failed");
            return;
        }

        // 不锁 surface：渲染服务要往里写
        fn(0, CFSTR("LCD"), surf, 0, 0);

        int nonblack = -1, total = 0;
        double avg = 0;
        if (IOSurfaceLock(surf, kIOSurfaceLockReadOnly, NULL) == 0) {
            const uint8_t *base = (const uint8_t *)IOSurfaceGetBaseAddress(surf);
            size_t rb = IOSurfaceGetBytesPerRow(surf);
            size_t rw = IOSurfaceGetWidth(surf), rh = IOSurfaceGetHeight(surf);
            if (base && rb >= rw * 4 && rw >= 64 && rh >= 64) {
                nonblack = 0;
                long long sum = 0;
                for (int gy = 0; gy < 64; gy++) {
                    const uint8_t *row = base + (size_t)((uint64_t)gy * rh / 64) * rb;
                    for (int gx = 0; gx < 64; gx++) {
                        const uint8_t *p = row + (size_t)((uint64_t)gx * rw / 64) * 4;
                        int v = p[0] + p[1] + p[2];
                        if (v > 24) nonblack++;
                        sum += v;
                        total++;
                    }
                }
                avg = total ? (double)sum / (double)total : 0.0;
            }
            IOSurfaceUnlock(surf, kIOSurfaceLockReadOnly, NULL);
        }
        eh_log(@"[probe] RenderDisplay(0,'LCD') 采样 nonblack=%d/%d avgRGBsum=%.1f", nonblack, total, avg);
        if (nonblack >= 200) {
            UIImage *img = eh_image_from_surface(surf);
            if (img) {
                eh_log(@"[probe] surface -> image %@", NSStringFromCGSize(img.size));
                eh_diag_save_capture(img);
                eh_log(@"[probe] ★ 静默截屏有画面（nonblack=%d），确认后下版切到它", nonblack);
            } else {
                eh_log(@"[probe] 画面非黑但 surface -> image 失败");
            }
        } else if (nonblack >= 0) {
            eh_log(@"[probe] ✗ 仍然全黑（nonblack=%d）", nonblack);
        } else {
            eh_log(@"[probe] ✗ surface 读不出来");
        }
        CFRelease(surf);
    }
}

// ===== 系统级截屏：注入「音量上 + 电源」组合键，让 SpringBoard 自己走系统截屏 =====
// 2.1.4 真机实测：只调 IOHIDEventCreateKeyboardEvent(5 参) + DispatchEvent 没有反应（DCIM 无新图），
// 也不锁屏 —— 说明事件根本没被 SpringBoard 当按键收下。
// 对照可正常工作的实现（witchan/ios-mcp HIDManager.m，外部 root 守护进程模拟硬件按键）补上三处关键缺失：
//   ① 6 参创建：IOHIDEventCreateKeyboardEvent(alloc, mach_absolute_time(), page, usage, down, 0)
//   ② IOHIDEventSetIntegerValue(ev, 4, 1)   // flags：内置事件
//   ③ IOHIDEventSetSenderID(ev, 0x8000000817319372)  // 真实 HID 发送者 ID，没有它事件会被当成伪造丢弃
// 客户端也用他们验证过的普通 IOHIDEventSystemClientCreate，不再用慢 5 秒的 CreateWithType。
typedef struct __IOHIDEventSystemClient *EHHIDClientRef;
typedef struct __IOHIDEvent *EHHIDEventRef;
extern EHHIDClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern EHHIDEventRef IOHIDEventCreateKeyboardEvent(CFAllocatorRef allocator, uint64_t timeStamp, uint32_t usagePage, uint32_t usage, Boolean down, uint32_t options);
extern void IOHIDEventSystemClientDispatchEvent(EHHIDClientRef client, EHHIDEventRef event);
extern void IOHIDEventSetSenderID(EHHIDEventRef event, uint64_t senderID);
extern void IOHIDEventSetIntegerValue(EHHIDEventRef event, uint32_t field, long value);

static uint64_t const kEHHIDButtonSenderID = 0x8000000817319372ULL;

static EHHIDClientRef eh_hid_dispatch_client(void) {
    static EHHIDClientRef c = NULL;
    static BOOL tried = NO;
    if (tried) return c;
    tried = YES;
    c = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    eh_log(@"[sysshot] client=%p senderID=0x%llx", c, (unsigned long long)kEHHIDButtonSenderID);
    if (!c) eh_log(@"[sysshot] 拿不到 HID 客户端");
    return c;
}

static void eh_hid_key(EHHIDClientRef c, uint32_t usage, BOOL down) {
    // usagePage 0x0C = Consumer：0xE9 音量上，0x30 电源键
    EHHIDEventRef ev = IOHIDEventCreateKeyboardEvent(kCFAllocatorDefault, mach_absolute_time(), 0x0C, usage, down, 0);
    if (!ev) {
        eh_log(@"[sysshot] 创建按键事件失败 usage=0x%x down=%d", usage, (int)down);
        return;
    }
    IOHIDEventSetIntegerValue(ev, 4, 1);
    IOHIDEventSetSenderID(ev, kEHHIDButtonSenderID);
    IOHIDEventSystemClientDispatchEvent(c, ev);
    CFRelease(ev);
}

/// 预热：仅创建一次 HID 派发客户端（实测首次创建耗时 5~8 秒），HUD 启动后在后台线程调用，点球时不再等
void eh_sysshot_warmup(void) {
    EHHIDClientRef c = eh_hid_dispatch_client();
    eh_log(@"[sysshot] warmup client=%p", c);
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
    eh_log(@"[sysshot] 组合键已派发（音量上↓ 60ms → 电源↓ 110ms → 电源↑ → 音量上↑），senderID 已带");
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

        // 2.1.9 探针：启动 3.5s 后在主队列试一次静默截屏，结果只进 hud.log，不影响点球路径
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            eh_probe_render_display();
        });

        CFRunLoopRun();
    }
}
