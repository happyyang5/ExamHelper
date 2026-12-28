#ifndef ExamHelper_Bridging_Header_h
#define ExamHelper_Bridging_Header_h

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 以 root 启动全局悬浮 HUD 进程（巨魔专用），成功返回 0
int eh_set_hud_enabled(int enabled);
/// 当前 HUD 进程是否在运行
int eh_is_hud_running(void);
/// HUD 守护进程（-watch）是否在运行
int eh_is_watchdog_running(void);
/// 杀掉 HUD 进程
void eh_exit_hud(void);
/// HUD 模式入口（由 main.swift 在带 -hud 参数时调用）
void eh_run_hud_main(int argc, char *argv[]);
/// HUD 守护进程入口（由 main.swift 在带 -watch 参数时调用，不返回）
void eh_run_watchdog(void);
/// HUD 主循环每拍调用一次，刷新心跳时间（watchdog 据此判断是否被挂起）
void eh_write_heartbeat(void);

/// 尝试直接抓取当前屏幕（私有 API，失败返回 nil）
UIImage * _Nullable eh_capture_screen_image(void);
/// 静默截屏准备（主线程调用）：缓存屏幕尺寸 + 解析 RenderDisplay 符号
void eh_silent_prepare(void);
/// 静默截屏：CARenderServerRenderDisplay 直接抓整屏，不产生相册截图；失败返回 nil
UIImage * _Nullable eh_silent_screen_image(void);
/// 尝试调用系统截屏（SBScreenShotter），成功返回 1
int eh_trigger_system_screenshot(void);
void eh_sysshot_warmup(void);
/// 启动全局触摸监听：点中悬浮球时通过通知 EH.HUD.Tap 通知 HUDViewController
void eh_start_touch_monitor(void);

/// 写诊断日志到共享目录 hud.log（设置页可读）
void eh_log_s(NSString *msg);
/// root 进程把共享目录属主归还给 mobile(501)
void eh_fix_data_ownership(void);
/// 当前进程物理内存占用（MB），剖析用
double eh_footprint_mb(void);

#ifdef __cplusplus
}
#endif

#endif
