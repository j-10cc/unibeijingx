#pragma once
#import "NCXAPI.h"
// Newton symbol spelling may differ from the spelling used by the caller.
FOUNDATION_EXPORT NSDictionary *UBXStandardImportControlReply(RefArg);
FOUNDATION_EXPORT void UBXRunStandardImport(NCDockProtocolController *, NSURL *);
