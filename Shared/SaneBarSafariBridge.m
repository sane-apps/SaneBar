#import <Foundation/Foundation.h>
#import <TargetConditionals.h>

#if TARGET_OS_OSX
#import <SafariServices/SafariServices.h>
#import <os/log.h>

// Work around Apple SafariServices SDK bug: SFSafariExtensionManager.h annotates
// completionHandler with NS_SWIFT_UI_ACTOR even though NSXPCConnection invokes it
// on a background XPC queue, causing Swift 6 strict isolation checks to SIGTRAP.
void sanebar_get_safari_extension_state(NSString *identifier, void (^completion)(NSInteger state)) {
    [SFSafariExtensionManager getStateOfSafariExtensionWithIdentifier:identifier
                                                    completionHandler:^(SFSafariExtensionState * _Nullable state, NSError * _Nullable error) {
        NSInteger code = (state == nil) ? -1 : (state.isEnabled ? 1 : 0);
        os_log(os_log_create("com.sanebar.app", "safari-state"),
               "extension state %{public}@ -> %ld (error %{public}@ %ld)",
               identifier, (long)code, error.domain ?: @"none", (long)error.code);
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(code);
        });
    }];
}
#endif
