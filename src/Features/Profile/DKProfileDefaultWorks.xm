// DKProfileDefaultWorks.xm — 进别人主页默认落在作品页，不进橱窗。
// 抖音用 AWEUserTabListModel.profileLandingTab 决定进主页时落在哪一页；
// 开了橱窗的账号会返回橱窗类型，这里一律返回 0（作品，profileTabType 0）。
// 作品页每个主页都有，返回 0 不会落空；想看橱窗时再手动点过去。

#import "DouyinHeaders.h"

%hook AWEUserTabListModel

- (NSInteger)profileLandingTab {
    return 0;
}

%end

%ctor {
    %init;
}
