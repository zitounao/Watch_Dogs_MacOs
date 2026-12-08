#import <Foundation/Foundation.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        NSURL *u = [NSURL fileURLWithPath:@(argv[1])];
        NSArray *keys = @[@"_NSURLApplicationPrefersGameModeDisabledKey", @"_NSURLApplicationIsIdentifiedGameKey"];
        for (NSString *k in keys) {
            id v = nil; NSError *e = nil;
            [u getResourceValue:&v forKey:k error:&e];
            printf("before %s = %s %s\n", k.UTF8String, [[v description] UTF8String] ?: "nil", e ? e.localizedDescription.UTF8String : "");
        }
        if (argc > 2) {
            NSError *e = nil;
            BOOL ok = [u setResourceValue:@YES forKey:@"_NSURLApplicationPrefersGameModeDisabledKey" error:&e];
            printf("set prefers-disabled: %s %s\n", ok ? "ok" : "failed", e ? e.localizedDescription.UTF8String : "");
            [u removeAllCachedResourceValues];
            id v = nil; [u getResourceValue:&v forKey:@"_NSURLApplicationPrefersGameModeDisabledKey" error:nil];
            printf("after = %s\n", [[v description] UTF8String] ?: "nil");
        }
    }
    return 0;
}
