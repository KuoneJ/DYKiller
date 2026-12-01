// DKPlaybackHideExtras.xm — 播放页多余元素隐藏：
// 暂停时出现的视频播放进度条（AWEFeedProgressSlider，含拖动寻址条），
// 图文作品底部的图片翻页指示器（AWEStoryProgressContainerView，分段条 / 圆点）。
// 都是直接隐藏，不影响播放与翻页本身。

#import "DouyinHeaders.h"

// 视频播放进度条：暂停时出现的那条寻址进度条，直接藏掉。
%hook AWEFeedProgressSlider

- (void)didMoveToSuperview {
    %orig;
    self.hidden = YES;
}

- (void)layoutSubviews {
    %orig;
    self.hidden = YES;
}

%end

// 图文翻页指示器：照片底部的分段条 / 圆点，直接藏掉。
%hook AWEStoryProgressContainerView

- (void)didMoveToSuperview {
    %orig;
    self.hidden = YES;
}

- (void)layoutSubviews {
    %orig;
    self.hidden = YES;
}

%end

// 搜同款：头文件里没有对应的类/入口（只有「拍同款」，是另一功能）。
// 0.7.13 只在 UIButton 的 didMoveToSuperview/layoutSubviews 里按标题匹配，
// 实测没藏掉——这东西不一定是 UIButton，标题也可能在布局之后才设。
// 0.7.14 改成三路兜底：
//  (1) UIButton：标题匹配 + setTitle:forState: 拦截（标题任何时候被设上都藏）；
//  (2) UILabel：文字匹配 + setText: 拦截，文字本身先藏，
//      再把它的父视图也藏了（父视图是那张小卡片时才藏：宽 <= 300、高 <= 80，
//      避免误伤到整个视频页）；
//  (3) 两处都只在文字恰好等于「搜同款」时动手，不碰别的文案。

static void DKHideSearchSameStyleCardForLabel(UILabel *label) {
    if (!label) return;
    if (![label.text isEqualToString:@"搜同款"]) return;
    label.hidden = YES;
    UIView *card = label.superview;
    if (card && card.bounds.size.width <= 300 && card.bounds.size.height <= 80) {
        card.hidden = YES;
    }
}

%hook UIButton

- (void)didMoveToSuperview {
    %orig;
    if ([self.titleLabel.text isEqualToString:@"搜同款"]) self.hidden = YES;
}

- (void)layoutSubviews {
    %orig;
    if ([self.titleLabel.text isEqualToString:@"搜同款"]) self.hidden = YES;
}

- (void)setTitle:(NSString *)title forState:(UIControlState)state {
    %orig(title, state);
    if ([title isEqualToString:@"搜同款"]) self.hidden = YES;
}

%end

%hook UILabel

- (void)didMoveToSuperview {
    %orig;
    DKHideSearchSameStyleCardForLabel(self);
}

- (void)layoutSubviews {
    %orig;
    DKHideSearchSameStyleCardForLabel(self);
}

- (void)setText:(NSString *)text {
    %orig(text);
    DKHideSearchSameStyleCardForLabel(self);
}

%end

%ctor {
    %init;
}
