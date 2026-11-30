// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#pragma once
#import <Cocoa/Cocoa.h>
FOUNDATION_EXPORT NSDictionary *UBXInspectNCX(NSURL *source, NSError **error);
FOUNDATION_EXPORT NSData *UBXPatchedExecutable(NSData *input, NSError **error);
FOUNDATION_EXPORT BOOL UBXInstallNCX(NSURL *source, NSURL *destination,
                                     NSURL *payload, BOOL updating,
                                     NSError **error);
FOUNDATION_EXPORT BOOL UBXManagedCopy(NSURL *app);
FOUNDATION_EXPORT NSArray<NSURL *> *UBXConflictingUserPlugins(void);
FOUNDATION_EXPORT NSDictionary *
UBXNCXSourceManifest(void); // Generated hashes only, no upstream payload.
