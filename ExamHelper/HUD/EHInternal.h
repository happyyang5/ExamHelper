#ifndef EHInternal_h
#define EHInternal_h

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// 写一行诊断日志到共享目录 hud.log（root 进程写入后会把属主还给 mobile）
void eh_log_s(NSString *msg);
void eh_log(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);

/// root 进程触碰过共享目录后，把目录内文件属主改回 mobile(501)，避免主 App 之后写不进去
void eh_fix_data_ownership(void);

/// 启动静音音频保活（防止 HUD 进程被系统挂起/回收）
void eh_start_keepalive(void);

/// 当前进程物理内存占用（MB），剖析用
double eh_footprint_mb(void);

#endif
