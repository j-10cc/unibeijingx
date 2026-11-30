// Stable source identifiers for standard-file UIDs.
#import "Source.h"
namespace ubx {
static NSString*identity(NSArray*parts){return sha256(jsonData(parts,true,true));}
NSString *standardSourceNamespace(Obj source,NSString *app){
 Obj who=source[@"identity"];
 need(contains(@[@"graph",@"ews"],source[@"provider"])&&str(who[@"service"])&&str(who[@"mailbox"])&&[who[@"mailbox"]length],@"online source binding missing");
 return identity(@[source[@"provider"],who[@"service"],who[@"mailbox"],app]);
}
NSString *standardSourceUIDKey(Obj source,NSString *app,NSString *collection,NSString *identifier){
 need(str(identifier)&&identifier.length,@"online record identity missing");
 if(eq(source[@"provider"],@"graph")&&eq(app,@"todos"))need(str(collection)&&collection.length,@"task collection identity missing");
 return identity(@[standardSourceNamespace(source,app),eq(source[@"provider"],@"graph")&&eq(app,@"todos")?collection:@"",identifier]);
}
} // namespace ubx
