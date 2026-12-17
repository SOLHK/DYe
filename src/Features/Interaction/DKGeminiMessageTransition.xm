#import "DKGeminiMessageTransition.h"

// 2.6.5 行为回归：进出消息页的聊天详情页完全交回系统与抖音原生导航转场及原生底栏快照通道
// （DKInstagramDockHooks / DKGlassTabBar），不在消息导航栈上接管 delegate、不隐藏真实底栏、
// 也不向底栏追加任何转场副本、缩放或压暗层，彻底消除进出聊天页时的底栏高度与显示异常。

BOOL DKGeminiMessageTransitionInFlight(void) {
    return NO;
}

BOOL DKGeminiMessageTransitionHandlesController(__unused UIViewController *controller) {
    return NO;
}
