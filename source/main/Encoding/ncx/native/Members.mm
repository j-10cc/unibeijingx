// Stable source member identities; metadata only, never member values.
#import "Source.h"
namespace ubx {
static NSString*nkind(NSString*k){if([k containsString:@"Phone"]||[k containsString:@"phone"])return @"phones";if([k containsString:@"Email"]||[k containsString:@"email"])return @"emails";if([k containsString:@"Address"]||[k containsString:@"address"])return @"addresses";return @"urls";}
static Obj components(){return @{@"street":@"address",@"Street":@"address",@"city":@"city",@"City":@"city",@"state":@"region",@"State":@"region",@"postalCode":@"postal_code",@"PostalCode":@"postal_code",@"countryOrRegion":@"country",@"CountryOrRegion":@"country"};}
void memberReport(Obj raw,NSXMLElement*xml,Obj result,NSMutableArray*report){
 NSString*id=result[@"id"];auto candidates=list();
 if(raw){
  for(NSString*k in @[@"businessPhones",@"homePhones",@"emailAddresses"]){NSArray*a=arr(raw[k])?raw[k]:@[];for(NSUInteger i=0;i<a.count;i++)[candidates addObject:@{@"key":format(@"%@[%lu]",k,(unsigned long)i),@"path":format(@"%@[%lu]",k,(unsigned long)i),@"kind":nkind(k)}];}
  for(NSString*k in @[@"mobilePhone",@"homeAddress",@"businessAddress",@"otherAddress",@"businessHomePage"])if(meaningful(raw[k]))[candidates addObject:@{@"key":k,@"path":k,@"kind":nkind(k)}];
 }else for(NSString*k in @[@"PhoneNumbers",@"EmailAddresses",@"PhysicalAddresses"]){NSArray*a=children(child(xml,k));for(NSUInteger i=0;i<a.count;i++){NSString*key=attr(a[i],@"Key");if(key.length)[candidates addObject:@{@"key":format(@"%@:%@",k,key),@"path":format(@"%@[%lu]",k,(unsigned long)i),@"kind":nkind(k),@"label":key.lowercaseString}];}}
 // Candidates use the mapper's collection order. Address primary selection is
 // resolved by its label, since EWS can promote a selected postal address.
 auto offsets=dict();auto emitted=list();auto seen=[NSMutableSet set];for(Obj c in candidates){if([seen containsObject:c[@"key"]])continue;[seen addObject:c[@"key"]];BOOL failed=NO;auto partial=list();for(Obj f in [report copy])if(eq(f[@"id"],id)&&!contains(@[@"converted",@"memberMap",@"memberFailure"],f[@"action"])){
  if(eq(f[@"field"],c[@"path"]))failed=YES;
  NSString*prefix=[c[@"path"]stringByAppendingString:@"."];if([f[@"field"]hasPrefix:prefix]){NSString*part=[f[@"field"]substringFromIndex:prefix.length];if(components()[part])[partial addObject:components()[part]];}
 }
 NSString*kind=c[@"kind"];NSUInteger index=[offsets[kind]unsignedIntegerValue];
 if(!failed&&eq(kind,@"addresses")){NSString*label=c[@"label"]?:@{@"homeAddress":@"home",@"businessAddress":@"business",@"otherAddress":@"other"}[c[@"key"]];NSArray*a=result[@"addresses"]?:@[];index=NSNotFound;for(NSUInteger i=0;i<a.count;i++)if(eq([a[i][@"label"]lowercaseString],label))index=i;if(index==NSNotFound)failed=YES;}
 if(!failed){[emitted addObject:@{@"id":id,@"application":@"names",@"action":@"memberMap",@"field":c[@"path"],@"memberKey":c[@"key"],@"memberKind":kind,@"index":@(index)}];offsets[kind]=@(index+1);}
 if(failed||partial.count)[emitted addObject:@{@"id":id,@"application":@"names",@"action":@"memberFailure",@"field":c[@"path"],@"memberKey":c[@"key"],@"memberKind":kind,@"components":partial,@"whole":@(failed)}];
 }
 for(Obj row in emitted)if(![report containsObject:row])[report addObject:row];
}
void fitMemberReport(Obj identifier,NSMutableArray*report){
 auto drops=dict();NSRegularExpression*re=[NSRegularExpression regularExpressionWithPattern:@"^(phones|emails|addresses|urls)\\[([0-9]+)\\]$" options:0 error:NULL];
 for(Obj f in report)if(eq(f[@"id"],identifier)&&!contains(@[@"converted",@"memberMap",@"memberFailure"],f[@"action"])){NSString*path=f[@"field"];NSTextCheckingResult*m=[re firstMatchInString:path options:0 range:NSMakeRange(0,path.length)];if(m){NSString*k=[path substringWithRange:[m rangeAtIndex:1]];if(!drops[k])drops[k]=[NSMutableSet set];[drops[k]addObject:@([[path substringWithRange:[m rangeAtIndex:2]]integerValue])];}}
 for(Obj f in [report copy])if(eq(f[@"id"],identifier)&&eq(f[@"action"],@"memberMap")){
  NSUInteger index=[f[@"index"]unsignedIntegerValue],before=0;for(NSNumber*n in drops[f[@"memberKind"]])if(n.unsignedIntegerValue<index)before++;
  [report removeObject:f];auto out=[f mutableCopy];
  if([drops[f[@"memberKind"]]containsObject:@(index)]){out[@"action"]=@"memberFailure";out[@"whole"]=@YES;out[@"components"]=@[];out[@"field"]=format(@"%@[%lu]",f[@"memberKind"],(unsigned long)index);[out removeObjectForKey:@"index"];}
  else out[@"index"]=@(index-before);[report addObject:out];
 }
}

}
