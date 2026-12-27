#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import "EHInternal.h"

/// 后台音频保活：播放一段循环静音，配合 Info.plist 的 UIBackgroundModes=audio，
/// 让 HUD（root）进程切到后台后不被系统挂起/回收，悬浮球才能常驻。
static AVAudioPlayer *gEHPlayer = nil;

static NSData *eh_silent_wav(void) {
    const uint32_t sampleRate = 22050;
    const uint32_t seconds = 1;
    const uint32_t dataSize = sampleRate * seconds * 2; // 16-bit mono
    const uint32_t chunkSize = 36 + dataSize;
    const uint16_t audioFormat = 1, channels = 1, bitsPerSample = 16;
    const uint16_t blockAlign = channels * bitsPerSample / 8;
    const uint32_t byteRate = sampleRate * blockAlign;

    NSMutableData *d = [NSMutableData dataWithCapacity:44 + dataSize];
    [d appendBytes:"RIFF" length:4];
    [d appendBytes:&chunkSize length:4];
    [d appendBytes:"WAVE" length:4];
    [d appendBytes:"fmt " length:4];
    uint32_t fmtSize = 16;
    [d appendBytes:&fmtSize length:4];
    [d appendBytes:&audioFormat length:2];
    [d appendBytes:&channels length:2];
    [d appendBytes:&sampleRate length:4];
    [d appendBytes:&byteRate length:4];
    [d appendBytes:&blockAlign length:2];
    [d appendBytes:&bitsPerSample length:2];
    [d appendBytes:"data" length:4];
    [d appendBytes:&dataSize length:4];
    [d increaseLengthBy:dataSize]; // 全 0 = 静音
    return d;
}

void eh_start_keepalive(void) {
    if (gEHPlayer) return;
    @try {
        NSError *err = nil;
        AVAudioSession *ses = [AVAudioSession sharedInstance];
        BOOL ok1 = [ses setCategory:AVAudioSessionCategoryPlayback
                        withOptions:AVAudioSessionCategoryOptionMixWithOthers
                              error:&err];
        eh_log(@"keepalive setCategory ok=%d err=%@", ok1, err.localizedDescription ?: @"-");
        err = nil;
        BOOL ok2 = [ses setActive:YES error:&err];
        eh_log(@"keepalive setActive ok=%d err=%@", ok2, err.localizedDescription ?: @"-");
        err = nil;
        NSData *wav = eh_silent_wav();
        AVAudioPlayer *p = [[AVAudioPlayer alloc] initWithData:wav error:&err];
        if (!p) {
            eh_log(@"keepalive AVAudioPlayer init failed: %@", err.localizedDescription ?: @"-");
            return;
        }
        p.numberOfLoops = -1;
        p.volume = 0.0;
        p.meteringEnabled = NO;
        BOOL ok3 = [p play];
        eh_log(@"keepalive play ok=%d duration=%.2f", ok3, p.duration);
        gEHPlayer = p;
    } @catch (NSException *e) {
        eh_log(@"keepalive exception %@: %@", e.name, e.reason);
    }
}
