#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "LiveActivity.h"

API_AVAILABLE(ios(17.0))
@interface SGLiveActivityBridge : NSObject
+ (void)end;
@end

void SGSetLiveActivityEnabled(BOOL on) {
    (void)on;
    if (@available(iOS 17.0, *)) {
        [SGLiveActivityBridge end];
        SGLog(@"live activity: off");
    }
}

%ctor {
    if (@available(iOS 17.0, *)) {
        SGSetEnabled(SGKeyLiveActivity, NO);
        dispatch_async(dispatch_get_main_queue(), ^{
            SGSetLiveActivityEnabled(NO);
        });
    }
}
