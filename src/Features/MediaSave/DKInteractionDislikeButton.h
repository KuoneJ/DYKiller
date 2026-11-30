// DKInteractionDislikeButton.h — 互动栏「不感兴趣」按钮：点一下把当前视频标为不感兴趣。

#ifndef DKInteractionDislikeButton_h
#define DKInteractionDislikeButton_h

#import <UIKit/UIKit.h>

@class AWEElementStackView;

/// 不感兴趣按钮行的 tag。
static const NSInteger DKDislikeButtonRowTag = 7702;

/// 右侧互动栈布局后确保/移除不感兴趣按钮行；不是右侧栈时直接返回。
/// 由 DKInteractionAppearanceApplyStack 调用。
void DKInteractionDislikeButtonApplyStack(AWEElementStackView *stack);

#endif /* DKInteractionDislikeButton_h */
