// DKInteractionLiquidFollowButton.h — 单独的液态关注按钮：椭圆形液态玻璃，中间白色加号。
// 原生关注按钮不动；点液态按钮关注作者；长按可上下左右拖动位置；圆角可在设置里调。

#ifndef DKInteractionLiquidFollowButton_h
#define DKInteractionLiquidFollowButton_h

#import <UIKit/UIKit.h>

@class AWEElementStackView;

/// 右侧互动栈布局后确保/移除液态关注按钮；不是右侧栈时直接返回。
/// 由 DKInteractionAppearanceApplyStack 调用。
void DKInteractionLiquidFollowButtonApplyStack(AWEElementStackView *stack);

#endif /* DKInteractionLiquidFollowButton_h */
