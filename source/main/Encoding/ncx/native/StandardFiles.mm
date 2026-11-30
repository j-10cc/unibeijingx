// Copyright 2026 UniBeijingX contributors. Apache-2.0.
// Standard file output only. Never opens a Dock session or changes sync state.
#import "Source.h"
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <cstdio>
#include <memory>
#include <sys/stat.h>
#include <unistd.h>
namespace ubx {
namespace {
NSString *escaped(Obj value) {
  NSString *s=string(value);
  s=[[s stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"] stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
  s=[s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
  s=[s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
  s=[s stringByReplacingOccurrencesOfString:@";" withString:@"\\;"];
  return [s stringByReplacingOccurrencesOfString:@"," withString:@"\\,"];
}
// Fixed ASCII property/parameter names only. User labels are values, not syntax.
struct Lines {
  __strong NSMutableData *data=[NSMutableData data];
  void raw(NSString *line) {
    need([line rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"\r\n"]].location==NSNotFound,@"content line injection");
    NSData *utf=[line dataUsingEncoding:NSUTF8StringEncoding];need(utf,@"invalid UTF-8");
    const unsigned char *p=(const unsigned char*)utf.bytes;size_t off=0;
    while(off<utf.length){size_t end=std::min(off+(off?74:75),utf.length);
      while(end<utf.length&&(p[end]&0xc0)==0x80)--end;
      if(off)[data appendBytes:" " length:1];[data appendBytes:p+off length:end-off];[data appendBytes:"\r\n" length:2];off=end;
    }
  }
  void text(NSString *key,Obj value){if(!none(value)&&[string(value) length])raw(format(@"%@:%@",key,escaped(value)));}
};
NSString *stamp(Time t,bool date=false){Civil c=civil(t);return date?format(@"%04d%02d%02d",c.year,c.month,c.day):format(@"%04d%02d%02dT%02d%02d%02d",c.year,c.month,c.day,c.hour,c.minute,c.second);}
NSString *dateValue(Obj s){return stamp(epoch+day(s)*60,true);}
NSString *nativeDate(long long minute,bool all){return stamp(epoch+minute*60,all);}
long long ni(Obj entry,NSString *key){return iv(slot(entry,key)[@"v"]);}
NSString *nt(Obj entry,NSString *key){Obj v=slot(entry,key);return v?sget(v,@"v"):@"";}
NSString *paragraphText(Obj entry,NSString *key){auto parts=list();for(Obj p in slot(entry,key)[@"v"])if(slot(p,@"text"))[parts addObject:nt(p,@"text")];return [parts componentsJoinedByString:@"\n"];}
NSString *note(Obj record){NSString *body=sget(record[@"body"],@"text");Obj details=record[@"details"];
  return truth(details)?format(@"%@%@【在线来源详情 v1】\n%@\n【详情结束】",body,body.length?@"\n\n":@"",jsonText(details,true)):body;
}
void categories(Lines &l,Obj record){Obj values=record[@"details"][@"categories"];if(!arr(values)||![values count])return;auto labels=list();for(Obj s in values){if(!str(s))return;[labels addObject:escaped(s)];}l.raw(format(@"CATEGORIES:%@",[labels componentsJoinedByString:@","]));}
NSString *uri(Obj input){NSString *s=string(input);return [s stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=%"]];}
NSData *png(Obj image){
  need(eq(image[@"width"],@96)&&eq(image[@"height"],@96),@"standard photo dimensions");NSData *bits=unhex(image[@"bits"]);
  const uint8_t header[]={0,0,0,0,0,12,0,0,0,0,0,0,0,96,0,96};need(bits.length==1168&&!memcmp(bits.bytes,header,16),@"standard photo bitmap");
  unsigned char pixels[96*96];const unsigned char *b=(const unsigned char*)bits.bytes;
  for(int y=0;y<96;y++)for(int x=0;x<96;x++)pixels[y*96+x]=(b[16+y*12+x/8]&(128>>(x%8)))?0:255;
  CGColorSpaceRef cs=CGColorSpaceCreateDeviceGray();CGContextRef ctx=CGBitmapContextCreate(pixels,96,96,8,96,cs,kCGImageAlphaNone);CGColorSpaceRelease(cs);need(ctx,@"photo context allocation");
  CGImageRef cg=CGBitmapContextCreateImage(ctx);CGContextRelease(ctx);need(cg,@"photo image allocation");
  NSMutableData *out=[NSMutableData data];CGImageDestinationRef dst=CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out,CFSTR("public.png"),1,NULL);
  if(!dst){CGImageRelease(cg);throw Error(@"photo PNG writer unavailable");}CGImageDestinationAddImage(dst,cg,NULL);bool ok=CGImageDestinationFinalize(dst);CFRelease(dst);CGImageRelease(cg);need(ok,@"photo PNG encoding");return out;
}
void warning(NSMutableArray *rows,NSString *uid,NSString *field,NSString *why){[rows addObject:@{@"uid":uid,@"field":field,@"reason":why}];}
// EWS CompleteName retains structured details alongside its display text.
// Unknown detail structures remain in NOTE instead of becoming invalid syntax.
NSString *detailText(Obj details, NSString *key, NSString *fallback=@"") {
  Obj value=details[key];
  if(str(value))return value;
  if(obj(value)&&str(value[@"text"]))return value[@"text"];
  return fallback;
}
NSData *vcard(Obj r,NSString *uid,Obj profile,NSMutableArray *warnings){
  Lines l;l.raw(@"BEGIN:VCARD");l.raw(@"VERSION:3.0");l.text(@"UID",uid);Obj n=get(r,@"name",@{}),d=get(r,@"details",@{});
  l.raw(format(@"N:%@;%@;%@;%@;%@",escaped(sget(n,@"last")),escaped(sget(n,@"first")),escaped(detailText(d,@"middleName")),escaped(sget(n,@"honorific")),escaped(detailText(d,@"suffix"))));
  NSString *full=detailText(d,@"displayName",format(@"%@%@",sget(n,@"last"),sget(n,@"first")));if(!full.length)full=sget(r,@"company",@"未命名联系人");l.text(@"FN",full);
  if(truth(r[@"company"])||detailText(d,@"department").length)l.raw(format(@"ORG:%@;%@",escaped(sget(r,@"company")),escaped(detailText(d,@"department"))));
  l.text(@"TITLE",r[@"jobTitle"]);l.text(@"NICKNAME",detailText(d,@"nickname"));
  if(eq(r[@"cardKind"],@"company")){l.raw(@"X-ABShowAs:COMPANY");warning(warnings,uid,@"cardKind",@"Use GB2312 Standard Import to retain company-card fields");}
  NSDictionary *types=@{@"home":@"HOME,VOICE",@"work":@"WORK,VOICE",@"mobile":@"CELL",@"fax":@"WORK,FAX",@"home_fax":@"HOME,FAX",@"car":@"CAR",@"other":@"VOICE"};
  for(Obj p in get(r,@"phones",@[]))l.text(format(@"TEL;TYPE=%@",types[p[@"label"]]?:@"VOICE"),p[@"value"]);
  NSUInteger index=0;for(Obj p in get(r,@"emails",@[])){NSString *item=format(@"item%lu",(unsigned long)++index);l.text([item stringByAppendingString:@".EMAIL;TYPE=INTERNET"],p[@"address"]);l.text([item stringByAppendingString:@".X-ABLabel"],p[@"label"]);}
  for(Obj a in get(r,@"addresses",@[])){NSString *item=format(@"item%lu",(unsigned long)++index);l.raw(format(@"%@.ADR:;%@;%@;%@;%@;%@;%@",item,escaped(sget(a,@"street2")),escaped(sget(a,@"street")),escaped(sget(a,@"city")),escaped(sget(a,@"region")),escaped(sget(a,@"postal")),escaped(sget(a,@"country"))));l.text([item stringByAppendingString:@".X-ABLabel"],a[@"label"]);}
  for(Obj u in get(r,@"urls",@[]))l.raw(format(@"URL:%@",uri(u)));
  if(truth(r[@"birthday"]))l.raw(format(@"BDAY:%@",dateValue(r[@"birthday"])));
  if(truth(r[@"anniversary"]))l.text(@"X-ANNIVERSARY",r[@"anniversary"]);
  l.text(@"X-UBX-BIRTHDAY-MODE",profile[@"birthdayMode"]);
  // Keep labels and anniversary readable for importers lacking those properties.
  Obj copyRecord=copy(r);auto details=(NSMutableDictionary*)copy(get(r,@"details",@{}));
  for(NSString*k in @[@"emails",@"addresses",@"anniversary"])if(truth(r[k]))details[k]=r[k];copyRecord[@"details"]=details;
  if(truth(r[@"photo"])){
    try{l.raw(format(@"PHOTO;ENCODING=b;TYPE=PNG:%@",[png(r[@"photo"])base64EncodedStringWithOptions:0]));warning(warnings,uid,@"photo",@"Use GB2312 Standard Import to retain the note image");}
    catch(const Error&e){details[@"photo"]=@"照片转换失败，其他联系人字段保留";warning(warnings,uid,@"photo",[NSString stringWithUTF8String:e.what()]);}
  }
  categories(l,r);l.text(@"NOTE",note(copyRecord));l.raw(@"END:VCARD");return l.data;
}
NSString *rrule(Obj entry,bool all){
  long long kind=ni(entry,@"repeatType"),info=ni(entry,@"mtgInfo");NSString *rule=nil;
  NSArray *week=@[@"SU",@"MO",@"TU",@"WE",@"TH",@"FR",@"SA"];
  if(kind==4)rule=format(@"FREQ=DAILY;INTERVAL=%lld",info%256);
  if(kind==2)rule=format(@"FREQ=MONTHLY;BYMONTHDAY=%lld",info);
  if(kind==3)rule=format(@"FREQ=YEARLY;BYMONTH=%lld;BYMONTHDAY=%lld",info/256,info%256);
  if(kind==0||kind==1||kind==7){auto days=list();long long mask=(info>>5)&127;for(int i=0;i<7;i++)if(mask&(1<<i))[days addObject:week[i]];
    rule=format(@"FREQ=%@;BYDAY=%@",kind==0?@"WEEKLY":kind==1?@"MONTHLY":@"YEARLY",[days componentsJoinedByString:@","]);
    if(kind!=0){auto positions=list();for(int i=0;i<5;i++)if(info&(1<<i))[positions addObject:i==4?@"-1":format(@"%d",i+1)];need(positions.count,@"native recurrence position");rule=[rule stringByAppendingFormat:@";BYSETPOS=%@",[positions componentsJoinedByString:@","]];}
    if(kind==7)rule=[rule stringByAppendingFormat:@";BYMONTH=%lld",info>>12];
  }
  need(rule,@"native recurrence not mapped");return [rule stringByAppendingFormat:@";UNTIL=%@",nativeDate(ni(entry,@"mtgStopDate"),all)];
}
void alarm(Lines &l,long long seconds,NSString *title){l.raw(@"BEGIN:VALARM");l.raw(@"ACTION:DISPLAY");l.raw(format(@"TRIGGER:%@PT%lldS",seconds<0?@"-":@"",llabs(seconds)));l.text(@"DESCRIPTION",title);l.raw(@"END:VALARM");}
void component(Lines &l,Obj entry,Obj r,NSString *uid,NSString *dtstamp,bool all,Obj recurrenceID=nil,bool cancelled=false){
  l.raw(@"BEGIN:VEVENT");l.text(@"UID",uid);l.raw(format(@"DTSTAMP:%@Z",dtstamp));
  NSString *type=all?@";VALUE=DATE":@"";long long start=ni(entry,@"mtgStartDate");
  if(recurrenceID)l.raw(format(@"RECURRENCE-ID%@:%@",type,nativeDate(iv(recurrenceID),all)));
  l.raw(format(@"DTSTART%@:%@",type,nativeDate(start,all)));
  long long duration=all?(truth(r[@"end"])?day(r[@"end"])-day(r[@"start"]):1440):ni(entry,@"mtgDuration");
  l.raw(format(@"DTEND%@:%@",type,nativeDate(start+duration,all)));l.text(@"SUMMARY",nt(entry,@"mtgText"));
  l.text(@"LOCATION",r[@"location"]);categories(l,r);l.text(@"DESCRIPTION",paragraphText(entry,@"notesData"));
  if(cancelled)l.raw(@"STATUS:CANCELLED");
  if(!recurrenceID&&slot(entry,@"repeatType")){
    l.raw([@"RRULE:" stringByAppendingString:rrule(entry,all)]);
    for(Obj pair in slot(entry,@"exceptions")[@"v"]){NSArray *v=pair[@"v"];if(eq(v[1][@"t"],@"nil"))l.raw(format(@"EXDATE%@:%@",type,nativeDate(iv(v[0][@"v"]),all)));}
  }
  Obj a=slot(entry,@"mtgAlarm");if(a&&!cancelled){long long delta=slot(entry,@"repeatType")?-iv(a[@"v"]):iv(a[@"v"])-start;alarm(l,delta*60,nt(entry,@"mtgText"));}
  l.raw(@"END:VEVENT");
}
NSData *calendarRecord(Obj r,NSString *uid,Obj profile,NSString *dtstamp,NSMutableArray *warnings){
  Obj file=projectNativeRecord(r,@"dates",profile),bundle=slot(file,@"bundle");NSArray *records=slot(bundle,@"records")[@"v"],*roots=slot(bundle,@"roots")[@"v"];
  Obj entry=slot(records[[roots[0][@"v"]unsignedIntegerValue]],@"entry");bool all=isTrue(r[@"allDay"]);Lines l;
  component(l,entry,r,uid,dtstamp,all,nil,isTrue(r[@"cancelled"]));
  for(Obj pair in slot(entry,@"exceptions")[@"v"]){NSArray *v=pair[@"v"];if(eq(v[1][@"t"],@"nil"))continue;
    Obj changed=nil;Series projected=seriesProject(r,profile[@"zone"]);
    for(Obj c in r[@"exceptions"])if(originalKey(r,c[@"originalStart"],profile[@"zone"],projected)==iv(v[0][@"v"]))changed=c[@"record"];
    component(l,v[1],changed?:@{},uid,dtstamp,all,v[0][@"v"]);
  }
  if(truth(r[@"recurrence"]))warning(warnings,uid,@"recurrence",@"Projected native rule/cutoff and exceptions preserved in ICS; use GB2312 Standard Import for native exceptions");
  return l.data;
}
NSData *todo(Obj r,NSString *uid,NSString *dtstamp,NSMutableArray *warnings){
  Lines l;l.raw(@"BEGIN:VTODO");l.text(@"UID",uid);l.raw(format(@"DTSTAMP:%@Z",dtstamp));l.text(@"SUMMARY",r[@"title"]);
  if(!truth(r[@"details"][@"sourceFields"][@"dueDate"]))l.raw(format(@"DUE;VALUE=DATE:%@",dateValue(r[@"due"])));
  l.raw(eq(r[@"status"],@"completed")?@"STATUS:COMPLETED":@"STATUS:NEEDS-ACTION");
  l.raw(eq(r[@"status"],@"completed")?@"PERCENT-COMPLETE:100":@"PERCENT-COMPLETE:0");
  l.raw(format(@"PRIORITY:%@",@{@"high":@1,@"normal":@5,@"low":@9}[r[@"importance"]]));
  Obj completed=r[@"details"][@"completedAt"];
  if(eq(r[@"status"],@"completed")&&truth(completed)){
    try{Time value=obj(completed)?instant(completed[@"dateTime"],completed[@"timeZone"]):instant(completed);l.raw(format(@"COMPLETED:%@Z",stamp(value)));}
    catch(const Error&e){warning(warnings,uid,@"completedAt",@"Completion timestamp retained in readable details");}
  }
  categories(l,r);l.text(@"DESCRIPTION",note(r));l.raw(@"END:VTODO");return l.data;
}
// A bounded, passive native projection accompanies the public standard fields.
// Its digest binds it to the complete logical record (including exceptions).
// Other vCard/iCalendar readers ignore these X-properties.
NSData *withProjection(NSData *standard, Obj file, NSString *app, bool undated=false) {
  NSString *text=[[NSString alloc]initWithData:standard encoding:NSUTF8StringEncoding];
  text=[text stringByReplacingOccurrencesOfString:@"\r\n " withString:@""];
  NSData *wire=encode(file,2,32768,ordinaryNodes);
  NSUInteger components=0;for(NSString *line in [text componentsSeparatedByString:@"\r\n"])
    if([@[@"BEGIN:VCARD",@"BEGIN:VEVENT",@"BEGIN:VTODO"]containsObject:line])components++;
  need(components>0&&components<=64,@"standard component group limit");
  Lines hints;hints.raw(@"X-UBX-IMPORT-VERSION:1");
  if(undated)hints.raw(@"X-UBX-UNDATED:TRUE");
  hints.raw(format(@"X-UBX-COMPONENTS:%lu",(unsigned long)components));
  hints.raw(format(@"X-UBX-STANDARD-SHA256:%@",sha256([text dataUsingEncoding:NSUTF8StringEncoding])));
  hints.raw(format(@"X-UBX-NATIVE:%@",[wire base64EncodedStringWithOptions:0]));
  // Keep VERSION immediately after BEGIN:VCARD.
  NSRange at=[text rangeOfString:eq(app,@"names")?@"VERSION:3.0\r\n":@"BEGIN:" ];
  NSUInteger offset=eq(app,@"names")?NSMaxRange(at):NSMaxRange([text rangeOfString:@"\r\n"]);
  Lines folded;for(NSString *line in [[text substringToIndex:offset]componentsSeparatedByString:@"\r\n"])if(line.length)folded.raw(line);
  [folded.data appendData:hints.data];
  for(NSString *line in [[text substringFromIndex:offset]componentsSeparatedByString:@"\r\n"])if(line.length)folded.raw(line);
  need(folded.data.length<=196608,@"standard record group exceeds 192 KiB");return folded.data;
}
NSData *withNative(NSData *standard, Obj r, NSString *app, Obj profile) {
  return withProjection(standard,projectNativeRecord(r,app,profile),app,
    eq(app,@"todos")&&truth(r[@"details"][@"sourceFields"][@"dueDate"]));
}
Obj ls(Obj frame,NSString *key){return frame&&eq(frame[@"t"],@"frame")?slot(frame,key):nil;}
// Native text can carry a class and inline style data after its UTF-16 terminator.
NSString *localText(Obj n) {
  if(!n)return @"";
  if(eq(n[@"t"],@"string"))return n[@"v"];
  if(!eq(n[@"t"],@"binary"))return @"";
  NSData *d=unhex(n[@"v"]);NSUInteger end=0;
  const unsigned char *p=(const unsigned char*)d.bytes;
  while(end+1<d.length&&(p[end]||p[end+1]))end+=2;
  return fromUTF16([d subdataWithRange:NSMakeRange(0,end)]);
}
Obj localCanonical(Obj n) {
  if(eq(n[@"t"],@"symbol")){
    NSString *name=[[NSString alloc]initWithData:unhex(n[@"v"]) encoding:NSASCIIStringEncoding];
    NSString *lower=name.lowercaseString;
    if(contains(@[@"notes",@"names",@"dates",@"todos",@"ubx.link",@"ubx.archive/1",@"ubx.archive/2",@"ubx.archive/3",@"person",@"company",@"worksite",@"group",@"owner",@"meeting",@"todo",@"para"],lower))return S(lower);
    return n;
  }
  if(eq(n[@"t"],@"array")){auto a=list();for(Obj x in n[@"v"])[a addObject:localCanonical(x)];return @{@"t":@"array",@"c":n[@"c"],@"v":a};}
  if(!eq(n[@"t"],@"frame"))return n;
  static NSDictionary *spellings;static dispatch_once_t once;dispatch_once(&once,^{
    auto d=dict();for(NSString*k in words(@"format records roots folders key kind soup entry source class target representation name group place sorton date topics unique text notes notesData first last honorific company title email emailAddrs addresses URLs phones bday anniversary mtgText mtgStartDate mtgDuration mtgAlarm repeatType mtgInfo mtgStopDate exceptions instanceNotesData mtgDone mtgPriority repeatInfo repeatDone lastRollover viewStationery"))d[k.lowercaseString]=k;spellings=d;
  });auto p=list();for(NSArray *pair in n[@"v"]){NSString*k=[[NSString alloc]initWithData:unhex(pair[0][@"v"]) encoding:NSASCIIStringEncoding];[p addObject:@[spellings[k.lowercaseString]?:k,localCanonical(pair[1])]];}return F(p);
}
NSString *localParagraphs(Obj e,NSString*k){auto a=list();for(Obj p in ls(e,k)[@"v"]){NSString*t=localText(ls(p,@"text"));if(t.length)[a addObject:t];}return [a componentsJoinedByString:@"\n"];}
NSData *localCard(Obj e,NSString *uid){
  Obj name=ls(e,@"name");auto record=dict(),names=dict();auto phones=list(),emails=list(),addresses=list(),urls=list();
  for(NSString*k in @[@"first",@"last",@"honorific"])names[k]=localText(ls(name,k));
  record[@"name"]=names;record[@"company"]=localText(ls(e,@"company"));record[@"jobTitle"]=localText(ls(e,@"title"));
  record[@"body"]=@{@"text":localParagraphs(e,@"notes")};
  NSString *display=[names[@"last"] stringByAppendingString:names[@"first"]];if(!display.length)display=localText(ls(e,@"sorton"));if(!display.length)display=localText(ls(e,@"group"));if(!display.length)display=localText(ls(e,@"place"));
  record[@"details"]=display.length?@{@"displayName":display}:@{};
  if(eq(ls(e,@"class"),S(@"company")))record[@"cardKind"]=@"company";
  for(Obj paragraph in ls(e,@"notes")[@"v"]){Obj bits=ls(ls(paragraph,@"icon"),@"bits");if(eq(bits[@"t"],@"binary")&&[bits[@"v"] length]==2336)record[@"photo"]=@{@"width":@96,@"height":@96,@"bits":bits[@"v"]};}
  for(Obj p in ls(e,@"phones")[@"v"]){NSString*v=localText(p);if(v.length)[phones addObject:@{@"label":@"other",@"value":v}];}record[@"phones"]=phones;
  NSString *email=localText(ls(e,@"email"));if(email.length)[emails addObject:@{@"address":email,@"label":@""}];
  for(Obj p in ls(e,@"emailAddrs")[@"v"]){NSString*v=localText(ls(p,@"email"));if(v.length)[emails addObject:@{@"address":v,@"label":@""}];}record[@"emails"]=emails;
  auto addAddress=^(Obj a){auto d=dict();for(NSArray*m in @[@[@"street",@"address"],@[@"street2",@"address2"],@[@"city",@"city"],@[@"region",@"region"],@[@"postal",@"postal_code"],@[@"country",@"country"]]){NSString*v=localText(ls(a,m[1]));if(v.length)d[m[0]]=v;}if(d.count)[addresses addObject:d];};
  addAddress(e);for(Obj a in ls(e,@"addresses")[@"v"])addAddress(a);record[@"addresses"]=addresses;
  for(Obj u in ls(e,@"URLs")[@"v"]){NSString*v=localText(u);if(v.length)[urls addObject:v];}record[@"urls"]=urls;
  for(NSArray*m in @[@[@"birthday",@"bday"],@[@"anniversary",@"anniversary"]])if(ls(e,m[1]))record[m[0]]=dateISO(epoch+iv(ls(e,m[1])[@"v"])*60,true);
  return vcard(record,uid,@{@"birthdayMode":@"contacts"},list());
}
NSData *localEvent(Obj entry,NSString*uid){
  // Render public text without altering the lossless native projection.
  std::function<Obj(Obj)> publicEntry=[&](Obj e)->Obj{Obj v=copy(e);for(NSString*k in @[@"mtgText"])if(ls(e,k))setSlot(v,k,T(localText(ls(e,k))));
    Obj notes=ls(e,@"notesData");if(notes){auto a=list();for(Obj p in notes[@"v"]){Obj t=ls(p,@"text");if(t)[a addObject:F(@[@[@"text",T(localText(t))]])];}setSlot(v,@"notesData",A(a));}return v;};
  bool all=eq(ls(entry,@"viewStationery"),S(@"cribNote"))||ni(entry,@"mtgDuration")==0;
  Lines l;NSString *stampValue=stamp(now());component(l,publicEntry(entry),@{},uid,stampValue,all);
  for(Obj pair in ls(entry,@"exceptions")[@"v"]){NSArray*v=pair[@"v"];if(!eq(v[1][@"t"],@"nil"))component(l,publicEntry(v[1]),@{},uid,stampValue,all,v[0][@"v"]);}
  return l.data;
}
NSData *localTodo(Obj e,NSString*uid){
  NSArray *topics=ls(e,@"topics")[@"v"];need(topics.count==1,@"select exactly one task topic");Obj t=topics[0];
  Lines l;l.raw(@"BEGIN:VTODO");l.text(@"UID",uid);l.raw(format(@"DTSTAMP:%@Z",stamp(now())));l.text(@"SUMMARY",localText(ls(t,@"text")));
  long long date=ni(e,@"date");Obj rule=ls(t,@"repeatInfo");if(date>0)l.raw(format(@"DUE;VALUE=DATE:%@",nativeDate(date,true)));
  if(rule){l.raw(format(@"DTSTART;VALUE=DATE:%@",nativeDate(ni(rule,@"mtgStartDate"),true)));if(ni(rule,@"repeatType")!=5)l.raw([@"RRULE:" stringByAppendingString:rrule(rule,true)]);}
  l.raw(eq(ls(t,@"mtgDone"),B(true))?@"STATUS:COMPLETED":@"STATUS:NEEDS-ACTION");
  long long priority=ni(t,@"mtgPriority");l.raw(format(@"PRIORITY:%d",priority<=0?1:priority>=2?9:5));
  Obj alarmDate=ls(t,@"remindForDate");if(alarmDate)l.text(@"DESCRIPTION",format(@"Newton reminder: %@",nativeDate(iv(alarmDate[@"v"]),true)));
  l.raw(@"END:VTODO");return l.data;
}
struct Output {
  FILE *file=nullptr;NSUInteger bytes=0;
  Output(NSString *path){file=fopen(path.fileSystemRepresentation,"wx");need(file,@"cannot create standard file");fchmod(fileno(file),0600);}
  ~Output(){if(file)fclose(file);}
  void write(NSData *d){need(bytes+d.length<=64*1024*1024,@"standard file size limit");need(fwrite(d.bytes,1,d.length,file)==d.length,@"standard file write failed");bytes+=d.length;}
  void finish(){need(fflush(file)==0&&fsync(fileno(file))==0,@"standard file flush failed");}
};
}
NSData *nativeStandardPart(Obj request){
  NSString *app=string(request[@"kind"]),*uid=string(request[@"uid"]);need(contains(@[@"names",@"dates",@"todos"],app)&&uid.length&&uid.length<=256,@"native standard selection");
  Obj bundle=localCanonical(decode([[NSData alloc]initWithBase64EncodedString:string(request[@"bundle"]) options:0]));
  pack(encode(bundle));NSArray *roots=slot(bundle,@"roots")[@"v"],*nodes=slot(bundle,@"records")[@"v"];
  need(roots.count==1&&nodes.count<=32,@"one bounded native root per standard component");
  NSUInteger root=[roots[0][@"v"]unsignedIntegerValue];need(root<nodes.count&&eq(slot(nodes[root],@"kind"),S(app)),@"native root application mismatch");
  Obj entry=slot(nodes[root],@"entry");NSData *standard=eq(app,@"names")?localCard(entry,uid):eq(app,@"dates")?localEvent(entry,uid):localTodo(entry,uid);
  Obj file=F(@[@[@"action",S(@"archiveImport")],@[@"kind",S(app)],@[@"bundle",bundle]]);
  return withProjection(standard,file,app);
}
void writeStandardFiles(Obj input,NSString *destination){
  need(obj(input)&&eq(input[@"schema"],@"ubx.online-snapshot/1")&&boolean(input[@"complete"]),@"canonical source snapshot required");
  NSArray *apps=array(input[@"applications"]);need(apps.count&&[NSSet setWithArray:apps].count==apps.count&&[[NSSet setWithArray:apps]isSubsetOfSet:[NSSet setWithArray:@[@"names",@"dates",@"todos"]]],@"selected standard applications");
  zone(input[@"zone"]);need(isTrue(input[@"zoneConfirmed"])&&contains(@[@"contacts",@"calendar"],input[@"birthdayMode"]),@"confirmed projection policy required");
  need(eq(get(input,@"calendarScope",@"all"),@"all"),@"all-history calendar scope required");
  NSFileManager *fm=NSFileManager.defaultManager;NSString *dest=destination.stringByStandardizingPath;
  need(![fm fileExistsAtPath:dest],@"standard output directory already exists; preserved unchanged");
  NSString *stage=[dest stringByAppendingFormat:@".partial-%@",NSUUID.UUID.UUIDString];
  need([fm createDirectoryAtPath:stage withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:NULL],@"cannot create standard output directory");
  @try{try{
    auto counts=dict(),seen=dict();auto reports=list(),warnings=list(),files=list();BOOL complete=isTrue(input[@"complete"])&&!truth(input[@"failures"]);NSString *dtstamp=stamp(now());
    std::map<std::string,std::unique_ptr<Output>> outputs;
    NSDictionary *filenames=@{@"names":@"contacts.vcf",@"dates":@"calendar.ics",@"todos":@"tasks.ics"};
    for(NSString *app in apps){counts[app]=@0;auto out=std::make_unique<Output>([stage stringByAppendingPathComponent:filenames[app]]);
      if(!eq(app,@"names")){Lines h;h.raw(@"BEGIN:VCALENDAR");h.raw(@"VERSION:2.0");h.raw(@"PRODID:-//UniBeijingX//GB2312 Encoding Standard Files//EN");h.raw(@"CALSCALE:GREGORIAN");h.text(@"X-UBX-PROJECTED-TIMEZONE",input[@"zone"]);out->write(h.data);}outputs[app.UTF8String]=std::move(out);
    }
    NSUInteger total=0;
    for(Obj original in array(input[@"sources"])){
      NSArray *selected=original[@"application"]?@[original[@"application"]]:apps;
      need([[NSSet setWithArray:selected]isSubsetOfSet:[NSSet setWithArray:apps]],@"source application outside selection");
      Obj profile=canonical(input);profile[@"applications"]=selected;
      // Collection binding belongs to the file/sync envelope, not the legacy
      // canonical snapshot validator. Validate each available record without
      // turning an incomplete enumeration into a complete sync scope.
      Obj fitting=[original mutableCopy];[fitting removeObjectForKey:@"application"];[fitting removeObjectForKey:@"collection"];
      BOOL sourceComplete=isTrue(original[@"complete"])&&!truth(original[@"nextPage"]);
      fitting[@"complete"]=@YES;fitting[@"nextPage"]=null();
      Obj source=preflight(profile,fitting,32768);source[@"complete"]=@(sourceComplete);
      if(original[@"collection"])source[@"collection"]=original[@"collection"];
      if(!isTrue(source[@"complete"])||truth(source[@"nextPage"])||truth(source[@"skipped"]))complete=NO;
      [reports addObject:@{@"provider":source[@"provider"],@"account":source[@"account"]?:@"",@"fields":source[@"fields"]?:@[],@"skipped":source[@"skipped"]?:@[]}];
      for(NSString *app in selected)for(Obj r in array(source[@"records"][app])){@autoreleasepool{
        need(++total<=10000,@"standard record count limit");NSString *key=standardSourceUIDKey(source,app,source[@"collection"]?:r[@"collection"],r[@"id"]),*uid=[@"urn:ubx:" stringByAppendingString:key];
        NSString *digest=sha256(jsonData(r,true,true));if(seen[uid]){need(eq(seen[uid],digest),@"source identity has conflicting contents");continue;}seen[uid]=digest;
        NSData *data=eq(app,@"names")?vcard(r,uid,input,warnings):eq(app,@"dates")?calendarRecord(r,uid,input,dtstamp,warnings):todo(r,uid,dtstamp,warnings);
        data=withNative(data,r,app,input);outputs[app.UTF8String]->write(data);counts[app]=@([counts[app]unsignedIntegerValue]+1);
      }}
    }
    for(NSString *app in apps){auto &out=outputs[app.UTF8String];if(!eq(app,@"names"))out->write([@"END:VCALENDAR\r\n" dataUsingEncoding:NSUTF8StringEncoding]);out->finish();[files addObject:@{@"kind":app,@"file":filenames[app],@"records":counts[app],@"bytes":@(out->bytes)}];}
    Obj report=@{@"schema":@"ubx.standard-files/1",@"complete":@(complete),@"files":files,@"zone":input[@"zone"],@"timeRepresentation":@"Newton-zone floating local times; projected native recurrence cutoff",@"birthdayMode":input[@"birthdayMode"],@"sources":reports,@"failures":input[@"failures"]?:@[],@"warnings":warnings,@"limitations":@[@"Stock NCX ignores VTODO; tasks.ics requires GB2312 Standard Import",@"UID is stable source identity, not a Newton record ID; Import does not deduplicate",@"Use GB2312 Standard Import for native projections and application receipts"]};
    atomicWrite([stage stringByAppendingPathComponent:@"report.json"],jsonData(report,true));
    // Fresh destination only; never merge a partial generation into prior output.
    need([fm moveItemAtPath:stage toPath:dest error:NULL],@"cannot publish standard output; old destination preserved");
  }catch(...){[fm removeItemAtPath:stage error:NULL];throw;}}
  @catch(NSException *e){[fm removeItemAtPath:stage error:NULL];@throw;}
}
} // namespace ubx
