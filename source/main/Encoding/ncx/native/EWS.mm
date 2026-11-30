// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Source.h"
#include <cmath>
namespace ubx {
NSString
    *const soapNS = @"http://schemas.xmlsoap.org/soap/envelope/",
           *const msgNS =
               @"http://schemas.microsoft.com/exchange/services/2006/messages",
           *const typeNS =
               @"http://schemas.microsoft.com/exchange/services/2006/types";
#include "EWSFields.inc"
NSArray<NSXMLElement *> *children(NSXMLNode *n) {
  auto a = list();
  for (NSXMLNode *x in n.children)
    if (x.kind == NSXMLElementKind)
      [a addObject:x];
  return a;
}
NSXMLElement *child(NSXMLNode *n, NSString *name, NSString *ns) {
  for (NSXMLElement *x in children(n))
    if (eq(x.localName, name) && eq(x.URI, ns ?: typeNS))
      return x;
  return nil;
}
NSString *xtext(NSXMLNode *n) {
  if (!n)
    return nil;
  auto s = [NSMutableString string];
  for (NSXMLNode *x in n.children) {
    if (x.kind == NSXMLElementKind)
      break;
    if (x.kind == NSXMLTextKind)
      [s appendString:x.stringValue ?: @""];
  }
  return s;
}
NSString *xstr(NSXMLNode *n, NSString *name, NSString *fallback) {
  NSXMLElement *c = child(n, name);
  return c ? (xtext(c) ?: @"") : fallback;
}
NSString *attr(NSXMLNode *n, NSString *k) {
  if (n.kind != NSXMLElementKind)
    return nil;
  return [(NSXMLElement *)n attributeForName:k].stringValue;
}
static Obj attributes(NSXMLElement *n) {
  auto d = dict();
  for (NSXMLNode *a in n.attributes)
    d[a.URI.length ? format(@"{%@}%@", a.URI, a.localName) : a.name] =
        a.stringValue ?: @"";
  return d;
}
Obj xvalue(NSXMLNode *n) {
  if (!n)
    return null();
  NSArray *a = children(n);
  Obj attrs = attributes((NSXMLElement *)n);
  NSString *s = xtext(n) ?: @"";
  if (!a.count && ![attrs count])
    return s;
  auto d = dict();
  if ([attrs count])
    d[@"attributes"] = attrs;
  if ([s stringByTrimmingCharactersInSet:NSCharacterSet
                                             .whitespaceAndNewlineCharacterSet]
          .length)
    d[@"text"] = s;
  if (a.count) {
    auto childrenValues = list();
    for (NSXMLNode *c in a)
      [childrenValues addObject:@{c.localName : xvalue(c)}];
    d[@"children"] = childrenValues;
  }
  return d;
}
NSXMLElement *elem(NSXMLElement *p, NSString *ns, NSString *name,
                   NSString *value, Obj attrs) {
  NSString *prefix = eq(ns, soapNS) ? @"s" : eq(ns, msgNS) ? @"m" : @"t";
  NSXMLElement *x =
      [[NSXMLElement alloc] initWithName:format(@"%@:%@", prefix, name) URI:ns];
  if (value)
    x.stringValue = value;
  for (NSString *k in attrs)
    [x addAttribute:[NSXMLNode attributeWithName:k
                                     stringValue:string(attrs[k])]];
  [p addChild:x];
  return x;
}
NSXMLElement *parseXML(NSData *data) {
  require(data.length <= responseLimit, @"Oversized EWS XML", @"protocol");
  NSString *s = [[NSString alloc] initWithData:data
                                      encoding:NSUTF8StringEncoding];
  NSString *upper = s.uppercaseString;
  bool zero = false;
  for (NSUInteger i = 0; i < s.length; i++)
    if ([s characterAtIndex:i] == 0)
      zero = true;
  require(s && !zero &&
              [upper rangeOfString:@"<!DOCTYPE"].location == NSNotFound &&
              [upper rangeOfString:@"<!ENTITY"].location == NSNotFound,
          @"Unsafe EWS XML", @"protocol");
  NSXMLDocument *d =
      [[NSXMLDocument alloc] initWithData:data
                                  options:NSXMLNodeLoadExternalEntitiesNever |
                                          NSXMLNodePreserveWhitespace
                                    error:NULL];
  require(d.rootElement != nil, @"Invalid EWS UTF-8 XML", @"protocol");
  size_t count = 0;
  std::function<void(NSXMLNode *, int)> scan = [&](NSXMLNode *n, int depth) {
    require(++count <= 50000 && depth <= 128, @"EWS XML node limit", @"limit");
    for (NSXMLNode *c in children(n))
      scan(c, depth + 1);
  };
  scan(d.rootElement, 0);
  return [d.rootElement copy];
}
static Obj xbool(NSXMLNode *n, NSString *k, bool required = true) {
  NSString *v = xstr(n, k);
  if (!v && !required)
    return nil;
  require(contains(@[ @"true", @"false", @"0", @"1" ], v),
          format(@"EWS %@ was not fetched as a Boolean", k),
          @"incomplete-detail");
  return @(eq(v, @"true") || eq(v, @"1"));
}
static Obj xint(NSXMLNode *n, NSString *k, Obj fallback = nil) {
  NSString *v = xstr(n, k);
  if (!v)
    return fallback;
  NSRegularExpression *r =
      [NSRegularExpression regularExpressionWithPattern:@"^-?[0-9]+$"
                                                options:0
                                                  error:NULL];
  require([r numberOfMatchesInString:v
                             options:0
                               range:NSMakeRange(0, v.length)] == 1,
          format(@"EWS %@ is not an integer", k));
  char *end;
  errno = 0;
  long long num = strtoll(v.UTF8String, &end, 10);
  require(!errno && !*end, format(@"EWS %@ is not an integer", k));
  return @(num);
}
NSString *xid(NSXMLElement *n) {
  NSString *i = attr(child(n, @"ItemId"), @"Id");
  require(i.length, @"EWS item identity missing", @"incomplete-detail");
  return i;
}
static NSArray *xstrings(NSXMLNode *n, NSString *k) {
  auto out = list();
  for (NSXMLNode *x in children(child(n, k)))
    [out addObject:xtext(x) ?: @""];
  return out;
}
static void checkFields(NSXMLElement *n, NSArray *allowed) {
  for (NSXMLElement *c in children(n)) {
    NSString *k = c.localName;
    require(eq(c.URI, typeNS), @"Foreign EWS item field", @"unsupported-field");
    if (contains(ewsUnsupported(), k)) {
      NSString *v = xtext(c);
      require(!children(c).count &&
                  contains(@[ @"", @"false", @"0" ], v ?: @""),
              format(@"Unsupported EWS content: %@", k), @"unsupported-field");
    } else if (!contains(allowed, k) && !contains(ewsMeta(), k))
      require(!meaningful(xvalue(c)), format(@"Unsupported EWS field: %@", k),
              @"unsupported-field");
  }
}
static Obj body(NSXMLElement *n) {
  NSXMLElement *b = child(n, @"Body");
  if (!b)
    return @{@"type" : @"text", @"text" : @""};
  require(!contains(@[ @"true", @"1" ], attr(b, @"IsTruncated")),
          @"EWS body is truncated", @"incomplete-detail");
  NSString *s = xtext(b) ?: @"";
  require(eq(attr(b, @"BodyType"), @"Text") || !s.length,
          @"HTML EWS body unsupported", @"unsupported-field");
  return @{@"type" : @"text", @"text" : s};
}
Obj ewsContact(NSXMLElement *n) {
  checkFields(n, ewsContactFields());
  auto r = [@{
    @"fetched" : @YES,
    @"id" : xid(n),
    @"kind" : @"contact",
    @"name" : dict(),
    @"phones" : list(),
    @"emails" : list(),
    @"addresses" : list(),
    @"body" : body(n),
    @"details" : dict()
  } mutableCopy];
  for (NSArray *p in @[ @[ @"GivenName", @"first" ], @[ @"Surname", @"last" ] ])
    if (truth(xstr(n, p[0])))
      r[@"name"][p[1]] = xstr(n, p[0]);
  NSXMLElement *complete = child(n, @"CompleteName");
  if (complete) {
    if (truth(xstr(complete, @"Title")))
      r[@"name"][@"honorific"] = xstr(complete, @"Title");
    for (NSArray *p in
         @[ @[ @"FirstName", @"GivenName" ], @[ @"LastName", @"Surname" ] ])
      require(!truth(xstr(complete, p[0])) ||
                  eq(xstr(complete, p[0]), xstr(n, p[1])),
              @"Conflicting EWS name components", @"unsupported-field");
    auto extra = dict();
    for (NSXMLElement *c in children(complete))
      if (!contains(@[ @"Title", @"FirstName", @"LastName" ], c.localName) &&
          truth(xtext(c)))
        extra[c.localName] = xtext(c);
    if (extra.count)
      r[@"details"][@"displayName"] = @{
        @"text" : xstr(n, @"DisplayName") ?: null(),
        @"completeName" : extra
      };
  }
  if (truth(xstr(n, @"CompanyName")))
    r[@"company"] = xstr(n, @"CompanyName");
  if (!truth(r[@"name"][@"first"]) && !truth(r[@"name"][@"last"]) &&
      truth(r[@"company"]))
    r[@"cardKind"] = @"company";
  if (truth(xstr(n, @"JobTitle")))
    r[@"jobTitle"] = xstr(n, @"JobTitle");
  NSDictionary *phoneTypes = @{
    @"HomePhone" : @"home",
    @"HomePhone2" : @"home",
    @"BusinessPhone" : @"work",
    @"BusinessPhone2" : @"work",
    @"MobilePhone" : @"mobile",
    @"BusinessFax" : @"fax",
    @"HomeFax" : @"home_fax",
    @"CarPhone" : @"car",
    @"OtherTelephone" : @"other"
  };
  for (NSXMLElement *p in children(child(n, @"PhoneNumbers"))) {
    NSString *k = attr(p, @"Key");
    require(k && phoneTypes[k], @"Unsupported EWS phone type",
            @"unsupported-field");
    if (truth(xtext(p)))
      [r[@"phones"] addObject:@{@"label" : phoneTypes[k], @"value" : xtext(p)}];
  }
  for (NSXMLElement *p in children(child(n, @"EmailAddresses")))
    if (truth(xtext(p)))
      [r[@"emails"] addObject:@{
        @"address" : xtext(p),
        @"label" : truth(attr(p, @"Name")) ? attr(p, @"Name")
                                           : (attr(p, @"Key") ?: @"")
      }];
  NSDictionary *components = @{
    @"Street" : @"street",
    @"City" : @"city",
    @"State" : @"region",
    @"PostalCode" : @"postal",
    @"CountryOrRegion" : @"country"
  };
  for (NSXMLElement *a in children(child(n, @"PhysicalAddresses"))) {
    NSString *k = attr(a, @"Key");
    require(contains(@[ @"Home", @"Business", @"Other" ], k),
            @"Unknown address category", @"unsupported-field");
    auto converted = [@{@"label" : k.lowercaseString} mutableCopy];
    for (NSXMLElement *c in children(a)) {
      require(components[c.localName], @"Unsupported address component",
              @"unsupported-field");
      if (truth(xtext(c)))
        converted[components[c.localName]] = xtext(c);
    }
    if ([converted count] > 1)
      [r[@"addresses"] addObject:converted];
  }
  NSString *primary = xstr(n, @"PostalAddressIndex");
  if (primary.length && !eq(primary, @"None")) {
    require(contains(@[ @"Home", @"Business", @"Other" ], primary),
            @"Unknown primary address category", @"unsupported-field");
    auto addresses = r[@"addresses"];
    for (NSUInteger i = 0; i < [addresses count]; i++)
      if (eq(addresses[i][@"label"], primary.lowercaseString)) {
        Obj first = addresses[i];
        [addresses removeObjectAtIndex:i];
        [addresses insertObject:first atIndex:0];
        break;
      }
  }
  for (NSArray *p in @[
         @[ @"Birthday", @"birthday" ],
         @[ @"WeddingAnniversary", @"anniversary" ]
       ])
    if (truth(xstr(n, p[0])))
      r[p[1]] = anniversary(xstr(n, p[0]));
  if (truth(xstr(n, @"BusinessHomePage")))
    r[@"urls"] = @[ xstr(n, @"BusinessHomePage") ];
  if (xstr(n, @"Notes"))
    require(eq(xstr(n, @"Notes"), r[@"body"][@"text"]),
            @"Unequal EWS Notes and Body", @"unsupported-field");
  NSDictionary *mapping = @{
    @"DisplayName" : @"displayName",
    @"FileAs" : @"fileAs",
    @"MiddleName" : @"middleName",
    @"Nickname" : @"nickname",
    @"Initials" : @"initials",
    @"Generation" : @"suffix",
    @"Department" : @"department",
    @"OfficeLocation" : @"office",
    @"AssistantName" : @"assistant",
    @"Manager" : @"manager",
    @"Profession" : @"profession",
    @"ImAddresses" : @"imAddresses",
    @"Children" : @"children",
    @"SpouseName" : @"spouse",
    @"Categories" : @"categories"
  };
  for (NSString *k in mapping) {
    Obj v = xvalue(child(n, k));
    if (meaningful(v) && !r[@"details"][mapping[k]])
      r[@"details"][mapping[k]] = v;
  }
  auto phonetic = dict();
  for (NSXMLElement *c in children(n))
    if ([c.localName hasPrefix:@"Phonetic"] && meaningful(xvalue(c)))
      phonetic[c.localName] = xvalue(c);
  if (phonetic.count)
    r[@"details"][@"phoneticName"] = phonetic;
  require(!truth(xstr(n, @"Subject")) ||
              eq(xstr(n, @"Subject"), xstr(n, @"DisplayName")) ||
              eq(xstr(n, @"Subject"), xstr(n, @"FileAs")),
          @"Distinct contact Subject is unsupported", @"unsupported-field");
  require((!xstr(n, @"Gender") ||
           contains(@[ @"0", @"Unspecified" ], xstr(n, @"Gender"))) &&
              !isTrue(xbool(n, @"ReminderIsSet", false)),
          @"Contact gender or reminder has no declared mapping",
          @"unsupported-field");
  require(
      (!xstr(n, @"Importance") || eq(xstr(n, @"Importance"), @"Normal")) &&
          (!xstr(n, @"Sensitivity") || eq(xstr(n, @"Sensitivity"), @"Normal")),
      @"Nondefault contact importance/sensitivity unsupported",
      @"unsupported-field");
  return r;
}
Obj ewsEvent(NSXMLElement *n) {
  if (isTrue(xbool(n, @"IsCancelled")))
    return nil;
  checkFields(n, ewsCalendarFields());
  NSString *kind = xstr(n, @"CalendarItemType");
  require(contains(@[ @"Single", @"Occurrence", @"Exception" ], kind),
          @"Unexpanded EWS calendar master", @"incomplete-detail");
  NSString *start = xstr(n, @"Start"), *end = xstr(n, @"End");
  require(start.length && end.length, @"EWS calendar time missing",
          @"incomplete-detail");
  auto r = [@{
    @"fetched" : @YES,
    @"id" : xid(n),
    @"kind" : @"event",
    @"title" : xstr(n, @"Subject", @""),
    @"start" : start,
    @"end" : end,
    @"allDay" : xbool(n, @"IsAllDayEvent"),
    @"reminderEnabled" : xbool(n, @"ReminderIsSet"),
    @"body" : body(n),
    @"details" : dict()
  } mutableCopy];
  instant(start);
  instant(end);
  if (isTrue(r[@"allDay"])) {
    NSString *z = attr(child(n, @"StartTimeZone"), @"Id"),
             *ez = attr(child(n, @"EndTimeZone"), @"Id");
    require(z.length, @"All-day source zone was not fetched",
            @"incomplete-detail");
    require(eq(z, ez), @"All-day zone mismatch", @"unsupported-field");
    r[@"reminderBase"] = start;
    for (NSString *k in @[ @"start", @"end" ]) {
      Time value = instant(r[k]);
      Time local =
          value +
          [zone(z)
              secondsFromGMTForDate:[NSDate
                                        dateWithTimeIntervalSince1970:value]];
      Civil c = civil(local);
      require(!c.hour && !c.minute && !c.second,
              @"All-day boundary is not source midnight");
      r[k] = dateISO(local, true);
    }
  }
  if (isTrue(r[@"reminderEnabled"])) {
    NSString *base = xstr(n, @"ReminderDueBy");
    Obj minutes = xint(n, @"ReminderMinutesBeforeStart");
    require(base && minutes, @"EWS reminder detail incomplete",
            @"incomplete-detail");
    r[@"reminderBase"] = base;
    r[@"reminderMinutes"] = minutes;
  }
  if (truth(xstr(n, @"Location")))
    r[@"location"] = xstr(n, @"Location");
  for (NSArray *p in @[
         @[ @"Organizer", @"organizer" ], @[ @"MyResponseType", @"response" ],
         @[ @"LegacyFreeBusyStatus", @"showAs" ],
         @[ @"Sensitivity", @"sensitivity" ], @[ @"Importance", @"importance" ]
       ])
    if (meaningful(xvalue(child(n, p[0]))))
      r[@"details"][p[1]] = xvalue(child(n, p[0]));
  NSArray *categories = xstrings(n, @"Categories");
  if (categories.count)
    r[@"details"][@"categories"] = categories;
  auto attendees = dict(), response = dict(), zones = dict(), meeting = dict();
  for (NSString *k in words(@"RequiredAttendees OptionalAttendees Resources"))
    if (meaningful(xvalue(child(n, k))))
      attendees[k] = xvalue(child(n, k));
  if (attendees.count)
    r[@"details"][@"attendees"] = attendees;
  for (NSString *k in words(
           @"MyResponseType IsMeeting IsOrganizer IsResponseRequested "
           @"AllowNewTimeProposal AppointmentReplyTime MeetingRequestWasSent "
           @"IsDraft"))
    if (child(n, k))
      response[k] = xvalue(child(n, k));
  if (response.count)
    r[@"details"][@"response"] = response;
  if (child(n, @"EnhancedLocation"))
    r[@"details"][@"location"] = xvalue(child(n, @"EnhancedLocation"));
  for (NSString *k in words(
           @"StartTimeZone EndTimeZone MeetingTimeZone TimeZone"))
    if (child(n, k))
      zones[k] = xvalue(child(n, k));
  if (zones.count)
    r[@"details"][@"sourceZone"] = zones;
  for (NSString *k in words(
           @"OnlineMeeting OnlineMeetingSettings IsOnlineMeeting "
           @"MeetingWorkspaceUrl NetShowUrl ConferenceType"))
    if (meaningful(xvalue(child(n, k))))
      meeting[k] = xvalue(child(n, k));
  if (meeting.count)
    r[@"details"][@"onlineMeeting"] = meeting;
  if (!eq(kind, @"Single")) {
    require(truth(xstr(n, @"UID")) && truth(xstr(n, @"OriginalStart")),
            @"EWS occurrence identity incomplete", @"incomplete-detail");
    instant(xstr(n, @"OriginalStart"));
    r[@"series"] = xstr(n, @"UID");
    r[@"originalStart"] = xstr(n, @"OriginalStart");
    r[@"exceptionsComplete"] = @YES;
    r[@"details"][@"originalStart"] = xstr(n, @"OriginalStart");
  }
  return r;
}
Obj ewsTask(NSXMLElement *n) {
  checkFields(n, ewsTaskFields());
  NSDictionary *states = @{
    @"NotStarted" : @"notStarted",
    @"Completed" : @"completed",
    @"InProgress" : @"inProgress",
    @"WaitingOnOthers" : @"waitingOnOthers",
    @"Deferred" : @"deferred"
  };
  NSString *status = xstr(n, @"Status");
  require(status && states[status], @"EWS task status missing",
          @"incomplete-detail");
  NSString *percent = xstr(n, @"PercentComplete");
  require(percent, @"EWS task progress not fetched", @"incomplete-detail");
  char *end;
  double p = strtod(percent.UTF8String, &end);
  require(!*end && std::isfinite(p) && p == floor(p) && p >= LLONG_MIN &&
              p < 9223372036854775808.0,
          @"Partial task progress unsupported", @"unsupported-field");
  auto r = [@{
    @"fetched" : @YES,
    @"id" : xid(n),
    @"kind" : @"task",
    @"title" : xstr(n, @"Subject", @""),
    @"due" : xstr(n, @"DueDate") ?: null(),
    @"status" : states[status],
    @"isComplete" : xbool(n, @"IsComplete"),
    @"percentComplete" : @((long long)p),
    @"importance" : xstr(n, @"Importance", @"").lowercaseString,
    @"reminderEnabled" : xbool(n, @"ReminderIsSet"),
    @"body" : body(n),
    @"details" : dict()
  } mutableCopy];
  for (NSArray *v in @[
         @[ @"StartDate", @"start" ], @[ @"CompleteDate", @"completedAt" ],
         @[ @"Recurrence", @"recurrence" ]
       ])
    if (meaningful(xvalue(child(n, v[0]))))
      r[@"details"][v[1]] = xvalue(child(n, v[0]));
  NSArray *categories = xstrings(n, @"Categories");
  if (categories.count)
    r[@"details"][@"categories"] = categories;
  NSXMLElement *rule = child(n, @"Recurrence");
  if (rule) {
    bool regen = false;
    std::function<void(NSXMLNode *)> scan = [&](NSXMLNode *x) {
      if ([x.localName rangeOfString:@"Regeneration"].location != NSNotFound)
        regen = true;
      for (NSXMLNode *c in children(x))
        scan(c);
    };
    scan(rule);
    r[@"unexpandedRegeneration"] = @(regen);
  }
  require(!isTrue(xbool(n, @"IsRecurring", false)) || rule,
          @"Task recurrence detail missing", @"incomplete-detail");
  require((!xstr(n, @"DelegationState") ||
           eq(xstr(n, @"DelegationState"), @"NoMatch")) &&
              !isTrue(xbool(n, @"IsTeamTask", false)),
          @"Delegated EWS task unsupported", @"unsupported-field");
  require(
      !truth(xstr(n, @"Owner")) || eq(xstr(n, @"DelegationState"), @"NoMatch"),
      @"Task owner/delegation state was not established", @"incomplete-detail");
  if (isTrue(r[@"reminderEnabled"]))
    r[@"reminderInstant"] = xstr(n, @"ReminderDueBy") ?: null();
  require(!xstr(n, @"Sensitivity") || eq(xstr(n, @"Sensitivity"), @"Normal"),
          @"Nondefault task sensitivity unsupported", @"unsupported-field");
  return r;
}
static NSDictionary *classes() {
  return @{
    @"names" : @"IPF.Contact",
    @"dates" : @"IPF.Appointment",
    @"todos" : @"IPF.Task"
  };
}
static NSDictionary *defaults() {
  return @{@"names" : @"contacts", @"dates" : @"calendar", @"todos" : @"tasks"};
}
EWS::EWS(Obj c, NSArray *a)
    : config(c), apps(a), version(get(c, @"version", @"Exchange2010_SP2")) {
  require(contains(
              @[
                @"Exchange2010_SP2", @"Exchange2013", @"Exchange2013_SP1",
                @"Exchange2016"
              ],
              version),
          @"Unsupported requested EWS schema version", @"capability");
  credentials = keyGet(format(@"ews:%@", c[@"account"])) ?: @{};
#ifdef UBX_NATIVE_TEST
  if (testState && !isTrue(testState[@"enforceCredentialBinding"]))
    return;
#endif
  if (!eq(c[@"auth"], @"kerberos"))
    for (NSString *k in @[ @"endpoint", @"mailbox", @"auth", @"username" ])
      require(eq(get(credentials, k, null()), get(c, k, null())),
              @"EWS endpoint/account changed; set credentials for this "
              @"configuration",
              @"login-required");
}
NSXMLElement *EWS::call(NSString *operation,
                        const std::function<void(NSXMLElement *)> &build) {
  require(contains(
              @[
                @"GetFolder", @"FindFolder", @"FindItem", @"GetItem",
                @"GetAttachment"
              ],
              operation),
          @"Only read-only EWS operations are permitted", @"permission");
  NSXMLElement *envelope = [[NSXMLElement alloc] initWithName:@"s:Envelope"
                                                          URI:soapNS];
  for (NSArray *p in
       @[ @[ @"s", soapNS ], @[ @"m", msgNS ], @[ @"t", typeNS ] ])
    [envelope addNamespace:[NSXMLNode namespaceWithName:p[0] stringValue:p[1]]];
  NSXMLElement *header = elem(envelope, soapNS, @"Header");
  elem(header, typeNS, @"RequestServerVersion", nil, @{@"Version" : version});
  elem(elem(header, typeNS, @"TimeZoneContext"), typeNS, @"TimeZoneDefinition",
       nil, @{@"Id" : @"UTC"});
  NSXMLElement *op = elem(elem(envelope, soapNS, @"Body"), msgNS, operation);
  build(op);
  NSData *payload =
      [[envelope XMLString] dataUsingEncoding:NSUTF8StringEncoding];
  for (int attempt = 0; attempt < 3; attempt++) {
    Response r = ewsPost(config, credentials, payload);
    require(r.status == 200 || r.status == 500,
            format(@"EWS HTTP status %d", r.status),
            (r.status == 401 || r.status == 403) ? @"login-required" : @"http");
    NSXMLElement *tree = parseXML(r.data);
    require(eq(tree.localName, @"Envelope") && eq(tree.URI, soapNS),
            @"EWS SOAP envelope missing", @"protocol");
    NSXMLElement *v =
        child(child(tree, @"Header", soapNS), @"ServerVersionInfo");
    require(attr(v, @"MajorVersion").length,
            @"EWS server version was not returned", @"capability");
    serverVersion = attributes(v);
    require([attr(v, @"MajorVersion") intValue] >= 14,
            @"EWS requires Exchange 2010 SP2 or newer", @"capability");
    NSXMLElement *body = child(tree, @"Body", soapNS);
    require(!child(body, @"Fault", soapNS),
            @"EWS SOAP fault; snapshot incomplete", @"protocol");
    NSXMLElement *response = child(
                     body, [operation stringByAppendingString:@"Response"],
                     msgNS),
                 *messages = child(response, @"ResponseMessages", msgNS);
    NSArray *entries = children(messages);
    require(entries.count == 1 &&
                eq([entries[0] localName],
                   [operation stringByAppendingString:@"ResponseMessage"]) &&
                eq([entries[0] URI], msgNS),
            @"EWS response does not match the read operation", @"protocol");
    NSXMLElement *message = entries[0];
    NSString *code = xtext(child(message, @"ResponseCode", msgNS));
    if (eq(operation, @"GetItem") && eq(code, @"ErrorItemNotFound"))
      throw Error(@"Record no longer available during detail read",
                  @"missing-record");
    if (eq(code, @"ErrorServerBusy") && attempt < 2) {
      NSString *backoff = nil;
      std::function<void(NSXMLNode *)> scan = [&](NSXMLNode *n) {
        if (eq(n.localName, @"Value") && eq(n.URI, typeNS) &&
            eq(attr(n, @"Name"), @"BackOffMilliseconds"))
          backoff = xtext(n);
        for (NSXMLNode *c in children(n))
          scan(c);
      };
      scan(message);
      double n = 1 << attempt;
      if (backoff) {
        NSString *value =
            [backoff stringByTrimmingCharactersInSet:
                         NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSRegularExpression *integer =
            [NSRegularExpression regularExpressionWithPattern:@"^[+-]?[0-9]+$"
                                                      options:0
                                                        error:NULL];
        require([integer
                    numberOfMatchesInString:value
                                    options:0
                                      range:NSMakeRange(0, value.length)] == 1,
                @"Invalid EWS backoff", @"throttled");
        char *end = nullptr;
        errno = 0;
        long long milliseconds = strtoll(value.UTF8String, &end, 10);
        require(!errno && !*end && milliseconds >= 0 && milliseconds <= 30000,
                @"EWS requested a long backoff; run again later", @"throttled");
        n = milliseconds / 1000.0;
      }
      require(n >= 0 && n <= 30,
              @"EWS requested a long backoff; run again later", @"throttled");
      delay(n);
      continue;
    }
    require(eq(attr(message, @"ResponseClass"), @"Success") &&
                eq(code, @"NoError"),
            format(@"EWS %@; snapshot incomplete", code ?: @"unknown error"),
            @"ews-response");
    return message;
  }
  throw Error(@"EWS server busy; no complete snapshot", @"throttled");
}
void EWS::folderID(NSXMLElement *p, NSString *identifier) {
  if (contains([defaults().allValues arrayByAddingObject:@"msgfolderroot"],
               identifier)) {
    NSXMLElement *f =
        elem(p, typeNS, @"DistinguishedFolderId", nil, @{@"Id" : identifier});
    elem(elem(f, typeNS, @"Mailbox"), typeNS, @"EmailAddress",
         config[@"mailbox"]);
  } else
    elem(p, typeNS, @"FolderId", nil, @{@"Id" : identifier});
}
NSXMLElement *EWS::shape(NSXMLElement *p, NSString *name, bool full) {
  NSXMLElement *s = elem(p, msgNS, name);
  elem(s, typeNS, @"BaseShape", full ? @"AllProperties" : @"IdOnly");
  if (full && eq(name, @"ItemShape"))
    elem(s, typeNS, @"BodyType", @"Best");
  return s;
}
Obj EWS::folder(NSString *identifier) {
  NSXMLElement *m = call(@"GetFolder", [&](NSXMLElement *op) {
    shape(op, @"FolderShape", true);
    folderID(elem(op, msgNS, @"FolderIds"), identifier);
  });
  NSArray *f = children(child(m, @"Folders", msgNS));
  require(f.count == 1, @"EWS folder not found", @"incomplete-detail");
  NSString *i = attr(child(f[0], @"FolderId"), @"Id");
  require(i.length, @"Folder ID missing");
  return @{
    @"id" : i,
    @"displayName" : xstr(f[0], @"DisplayName", @""),
    @"folderClass" : xstr(f[0], @"FolderClass", @"")
  };
}
static bool last(NSXMLElement *root) {
  NSString *v = attr(root, @"IncludesLastItemInRange");
  require(contains(@[ @"true", @"false", @"0", @"1" ], v),
          @"EWS completeness flag missing", @"pagination");
  return eq(v, @"true") || eq(v, @"1");
}
static long long offset(NSXMLElement *root) {
  NSString *v = attr(root, @"IndexedPagingOffset");
  require(
      v.length &&
          [v rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet]
                                         invertedSet]]
                  .location == NSNotFound,
      @"EWS paging offset missing", @"pagination");
  return v.longLongValue;
}
Obj EWS::discover() {
  auto collections = dict();
  for (NSString *app in apps)
    collections[app] = [NSMutableArray arrayWithObject:folder(defaults()[app])];
  long long position = 0;
  for (;;) {
    NSXMLElement *m = call(@"FindFolder", [&](NSXMLElement *op) {
      [op addAttribute:[NSXMLNode attributeWithName:@"Traversal"
                                        stringValue:@"Deep"]];
      shape(op, @"FolderShape", true);
      elem(op, msgNS, @"IndexedPageFolderView", nil, @{
        @"MaxEntriesReturned" : @"100",
        @"Offset" : format(@"%lld", position),
        @"BasePoint" : @"Beginning"
      });
      folderID(elem(op, msgNS, @"ParentFolderIds"), @"msgfolderroot");
    });
    NSXMLElement *root = child(m, @"RootFolder", msgNS);
    pages++;
    require(pages <= pageLimit && root, @"EWS discovery incomplete",
            @"pagination");
    NSXMLElement *folders = child(root, @"Folders");
    require(folders, @"EWS folder page missing", @"pagination");
    for (NSXMLElement *f in children(folders))
      for (NSString *app in apps)
        if (eq(xstr(f, @"FolderClass"), classes()[app])) {
          NSString *i = attr(child(f, @"FolderId"), @"Id");
          require(i.length, @"Folder ID missing");
          bool found = false;
          for (Obj d in collections[app])
            if (eq(d[@"id"], i))
              found = true;
          if (!found)
            [collections[app] addObject:@{
              @"id" : i,
              @"displayName" : xstr(f, @"DisplayName", @""),
              @"folderClass" : classes()[app]
            }];
        }
    if (last(root))
      break;
    long long next = offset(root);
    require(next > position, @"EWS folder cursor did not advance",
            @"pagination");
    position = next;
  }
  return @{
    @"provider" : @"ews",
    @"account" : config[@"account"],
    @"serverVersion" : serverVersion ?: null(),
    @"collections" : collections,
    @"authentication" : config[@"auth"]
  };
}
NSArray *EWS::find(NSString *folder) {
  auto result = list();
  long long position = 0;
  for (;;) {
    NSXMLElement *m = call(@"FindItem", [&](NSXMLElement *op) {
      [op addAttribute:[NSXMLNode attributeWithName:@"Traversal"
                                        stringValue:@"Shallow"]];
      shape(op);
      elem(op, msgNS, @"IndexedPageItemView", nil, @{
        @"MaxEntriesReturned" : @"100",
        @"Offset" : format(@"%lld", position),
        @"BasePoint" : @"Beginning"
      });
      folderID(elem(op, msgNS, @"ParentFolderIds"), folder);
    });
    NSXMLElement *root = child(m, @"RootFolder", msgNS);
    pages++;
    require(root && pages <= pageLimit, @"EWS page limit or missing page",
            @"pagination");
    NSXMLElement *items = child(root, @"Items");
    require(items, @"EWS item page missing", @"pagination");
    [result addObjectsFromArray:children(items)];
    require(result.count <= itemLimit, @"EWS item scan limit", @"limit");
    if (last(root))
      return result;
    long long next = offset(root);
    require(next > position, @"EWS item cursor did not advance", @"pagination");
    position = next;
  }
}
NSXMLElement *EWS::detail(NSString *identifier, NSString *app) {
  NSXMLElement *m = call(@"GetItem", [&](NSXMLElement *op) {
    NSXMLElement *s = shape(op, @"ItemShape", true),
                 *props = elem(s, typeNS, @"AdditionalProperties");
    auto fields = [NSMutableArray arrayWithObject:@"item:HasAttachments"];
    if (eq(app, @"names"))
      [fields addObject:@"contacts:HasPicture"];
    if (eq(app, @"dates"))
      [fields addObjectsFromArray:@[
        @"calendar:StartTimeZone", @"calendar:EndTimeZone",
        @"calendar:OriginalStart"
      ]];
    for (NSString *k in fields)
      elem(props, typeNS, @"FieldURI", nil, @{@"FieldURI" : k});
    elem(elem(op, msgNS, @"ItemIds"), typeNS, @"ItemId", nil,
         @{@"Id" : identifier});
  });
  NSArray *items = children(child(m, @"Items", msgNS));
  require(items.count == 1, @"EWS detail missing", @"incomplete-detail");
  require(eq(xid(items[0]), identifier),
          @"EWS identity changed during detail read", @"incomplete-detail");
  return items[0];
}
NSData *EWS::contactPhoto(NSXMLElement *entry) {
  for (NSXMLElement *a in children(child(entry, @"Attachments"))) {
    if (!eq(a.localName, @"FileAttachment") ||
        (!contains(@[ @"true", @"1" ], xstr(a, @"IsContactPhoto")) &&
         !eq(xstr(a, @"Name", @"").lowercaseString, @"contactpicture.jpg")))
      continue;
    NSString *i = attr(child(a, @"AttachmentId"), @"Id");
    require(i.length, @"Contact photo attachment ID missing",
            @"incomplete-detail");
    NSXMLElement *m = call(@"GetAttachment", [&](NSXMLElement *op) {
      elem(elem(op, msgNS, @"AttachmentIds"), typeNS, @"AttachmentId", nil,
           @{@"Id" : i});
    });
    NSArray *images = children(child(m, @"Attachments", msgNS));
    require(images.count == 1, @"Photo attachment detail missing",
            @"incomplete-detail");
    NSString *raw = xstr(images[0], @"Content");
    require(raw, @"Photo attachment content missing", @"incomplete-detail");
    NSData *d = [[NSData alloc] initWithBase64EncodedString:raw options:0];
    require(d, @"Photo attachment encoding invalid");
    return d;
  }
  return nil;
}
Obj EWS::fetch(Obj selection) {
  auto records = dict();
  auto skipped = list(), fields = list();
  for (NSString *app in selection[@"applications"])
    records[app] = list();
  for (NSString *app in selection[@"applications"]) {
    auto seen = dict();
    for (NSString *fid in config[@"collections"][app]) {
      Obj f = folder(fid);
      require(eq(f[@"folderClass"], classes()[app]),
              @"Selected EWS folder class does not match application",
              @"capability");
      auto visited = [NSMutableSet set];
      for (NSXMLElement *summary in find(f[@"id"])) {
        NSString *identifier;
        try {
          identifier = xid(summary);
        } catch (const Error &e) {
          skip(skipped, app, nil, e);
          continue;
        }
        require(![visited containsObject:identifier],
                @"Duplicate EWS ID in item pages", @"pagination");
        [visited addObject:identifier];
        Obj mapped;
        try {
          NSXMLElement *raw = detail(identifier, app);
          require(eq(raw.localName, @{
                    @"names" : @"Contact",
                    @"dates" : @"CalendarItem",
                    @"todos" : @"Task"
                  }[app]),
                  @"Unsupported EWS item class", @"unsupported-field");
          mapped = ewsProjection(raw, app, fields, selection);
          bool marked = false;
          if (eq(app, @"names"))
            for (NSXMLElement *a in children(child(raw, @"Attachments")))
              if (contains(@[ @"true", @"1" ], xstr(a, @"IsContactPhoto")) ||
                  eq(xstr(a, @"Name", @"").lowercaseString,
                     @"contactpicture.jpg"))
                marked = true;
          if (eq(app, @"names") &&
              (contains(@[ @"true", @"1" ], xstr(raw, @"HasPicture")) ||
               marked)) {
            try {
              NSData *image = contactPhoto(raw);
              require(image, @"No contact photo attachment");
              mapped[@"photo"] = photo(image);
              Fields(app, identifier, fields)
                  .changed(@"photo",
                           @"Auto-oriented, reduced to 96 x 96, dithered to "
                           @"monochrome in contact notes",
                           @"converted");
            } catch (const Error &e) {
              if (!contains(
                      @[
                        @"invalid-source", @"incomplete-detail",
                        @"missing-record", @"limit", @"protocol", @"validation"
                      ],
                      e.code))
                throw;
              Fields(app, identifier, fields)
                  .changed(@"photo", [NSString stringWithUTF8String:e.what()]);
            }
          }
          if (eq(app, @"dates") &&
              eq(xstr(raw, @"CalendarItemType"), @"RecurringMaster")) {
            mapped[@"exceptions"] = list();
            NSArray *changes = children(child(raw, @"ModifiedOccurrences"));
            for (NSUInteger i = 0; i < changes.count; i++) {
              NSString *changedID = nil;
              try {
                changedID = xid(changes[i]);
                NSXMLElement *changed = detail(changedID, @"dates");
                Obj projected =
                    ewsProjection(changed, @"dates", fields, selection);
                [mapped[@"exceptions"] addObject:@{
                  @"originalStart" : truth(xstr(changes[i], @"OriginalStart"))
                      ? xstr(changes[i], @"OriginalStart")
                      : (xstr(changed, @"OriginalStart") ?: null()),
                  @"record" : projected
                }];
              } catch (const Error &e) {
                Fields(app, identifier, fields)
                    .failed(format(@"exceptions[%lu]%@", (unsigned long)i,
                                   changedID ? format(@"/%@", changedID) : @""),
                            e);
                markIncompleteSeries(mapped, format(@"exceptions[%lu]", (unsigned long)i),
                                     changedID, xstr(changes[i], @"OriginalStart"));
              }
            }
            auto deleted = list();
            for (NSXMLNode *x in children(child(raw, @"DeletedOccurrences")))
              [deleted addObject:xstr(x, @"Start") ?: null()];
            mapped[@"deletedDates"] = deleted;
          }
        } catch (const Error &e) {
          skip(skipped, app, identifier, e);
          continue;
        }
        if (seen[identifier])
          require(eq(seen[identifier], mapped),
                  @"EWS source changed across selected collections",
                  @"incomplete-detail");
        else {
          seen[identifier] = mapped;
          [records[app] addObject:mapped];
        }
      }
    }
  }
  for (NSString *app in selection[@"applications"]) {
    auto keep = list();
    for (Obj r in records[app]) {
      bool excluded = false;
      for (Obj row in skipped)
        if (eq(row[@"application"], app) && eq(row[@"id"], r[@"id"]))
          excluded = true;
      if (!excluded)
        [keep addObject:r];
    }
    records[app] = keep;
  }
  auto result = [@{
    @"identity" : @{@"service":https(config[@"endpoint"]).URL.absoluteString,@"mailbox":[config[@"mailbox"]lowercaseString]},
    @"provider" : @"ews",
    @"account" : config[@"account"],
    @"complete" : @YES,
    @"nextPage" : null(),
    @"records" : records
  } mutableCopy];
  if (skipped.count)
    result[@"skipped"] = skipped;
  if (fields.count)
    result[@"fields"] = fields;
  return result;
}
} // namespace ubx
