// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Source.h"
namespace ubx {
static NSArray *meta() {
  return words(@"id changeKey createdDateTime lastModifiedDateTime "
               @"parentFolderId bodyLastModifiedDateTime bodyPreview iCalUId "
               @"uid transactionId webLink @odata.etag");
}
static NSDictionary *contactDetails() {
  return @{
    @"displayName" : @"displayName",
    @"fileAs" : @"fileAs",
    @"middleName" : @"middleName",
    @"nickName" : @"nickname",
    @"initials" : @"initials",
    @"generation" : @"suffix",
    @"department" : @"department",
    @"officeLocation" : @"office",
    @"assistantName" : @"assistant",
    @"manager" : @"manager",
    @"profession" : @"profession",
    @"imAddresses" : @"imAddresses",
    @"children" : @"children",
    @"spouseName" : @"spouse",
    @"categories" : @"categories"
  };
}
NSArray *graphContactFields() {
  return words(
      @"givenName surname title companyName jobTitle businessPhones homePhones "
      @"mobilePhone emailAddresses businessAddress homeAddress otherAddress "
      @"businessHomePage birthday personalNotes yomiCompanyName yomiGivenName "
      @"yomiSurname primaryEmailAddress secondaryEmailAddress "
      @"tertiaryEmailAddress");
}
NSArray *graphEventFields() {
  return words(
      @"subject start end isAllDay isReminderOn reminderMinutesBeforeStart "
      @"body location locations organizer attendees responseStatus "
      @"responseRequested showAs sensitivity categories onlineMeeting "
      @"onlineMeetingUrl onlineMeetingProvider isOnlineMeeting importance "
      @"originalStartTimeZone originalEndTimeZone type seriesMasterId "
      @"originalStart isCancelled recurrence isOrganizer hideAttendees isDraft "
      @"allowNewTimeProposals cancelledOccurrences occurrenceId");
}
NSArray *graphTaskFields() {
  return words(
      @"title body dueDateTime status importance isReminderOn reminderDateTime "
      @"startDateTime completedDateTime categories recurrence");
}
NSArray *graphUnsupported() {
  return words(@"photo hasAttachments attachments extensions "
               @"singleValueExtendedProperties multiValueExtendedProperties "
               @"checklistItems linkedResources");
}
NSArray *graphMeta() { return meta(); }
NSDictionary *graphContactDetails() { return contactDetails(); }
NSArray *graphNullable(NSString *app) {
  if (eq(app, @"names")) {
    auto a = [graphContactFields() mutableCopy];
    [a removeObjectsInArray:@[
      @"primaryEmailAddress", @"secondaryEmailAddress", @"tertiaryEmailAddress"
    ]];
    [a addObjectsFromArray:contactDetails().allKeys];
    return a;
  }
  if (eq(app, @"dates"))
    return words(@"body location locations organizer attendees responseStatus "
                 @"categories onlineMeeting onlineMeetingUrl "
                 @"onlineMeetingProvider recurrence seriesMasterId "
                 @"originalStart originalStartTimeZone originalEndTimeZone");
  return words(@"dueDateTime reminderDateTime startDateTime completedDateTime "
               @"recurrence categories body");
}
static Obj details(Obj record, NSDictionary *mapping) {
  auto d = dict();
  for (NSString *k in mapping)
    if (meaningful(record[k]))
      d[mapping[k]] = record[k];
  return d;
}
static void unsupported(Obj r) {
  if (has(r, @"hasAttachments"))
    require(boolean(r[@"hasAttachments"]), @"Attachment discovery incomplete",
            @"incomplete-detail");
  for (NSString *k in graphUnsupported())
    require(!meaningful(r[k]), format(@"Unsupported source content: %@", k),
            @"unsupported-field");
}
static Obj plainBody(Obj value) {
  require(keys(value, @[ @"contentType", @"content" ]),
          @"Missing source body detail", @"incomplete-detail");
  required(value, @[ @"contentType", @"content" ]);
  require(str(value[@"content"]), @"Invalid source body");
  require(eq([string(value[@"contentType"]) lowercaseString], @"text") ||
              !truth(value[@"content"]),
          @"HTML body needs an unsupported rich-text mapping",
          @"unsupported-field");
  return @{@"type" : @"text", @"text" : value[@"content"]};
}
static NSString *timestamp(Obj value) {
  require(keys(value, @[ @"dateTime", @"timeZone" ]), @"Missing date/time zone",
          @"incomplete-detail");
  required(value, @[ @"dateTime", @"timeZone" ]);
  return [dateISO(instant(value[@"dateTime"], value[@"timeZone"]), false, true)
      stringByAppendingString:@"Z"];
}
Obj graphContact(Obj record) {
  required(record,
           words(@"id givenName surname companyName businessPhones homePhones "
                 @"mobilePhone emailAddresses homeAddress businessAddress "
                 @"otherAddress personalNotes birthday"));
  known(record,
        [[graphContactFields()
            arrayByAddingObjectsFromArray:contactDetails().allKeys]
            arrayByAddingObjectsFromArray:graphUnsupported()],
        meta());
  unsupported(record);
  Obj r = [@{
    @"fetched" : @YES,
    @"id" : record[@"id"],
    @"kind" : @"contact",
    @"name" : dict(),
    @"phones" : list(),
    @"emails" : list(),
    @"addresses" : list(),
    @"body" : @{
      @"type" : @"text",
      @"text" : truth(record[@"personalNotes"]) ? record[@"personalNotes"] : @""
    },
    @"details" : details(record, contactDetails())
  } mutableCopy];
  for (NSArray *p in @[
         @[ @"givenName", @"first" ], @[ @"surname", @"last" ],
         @[ @"title", @"honorific" ]
       ])
    if (truth(record[p[0]]))
      r[@"name"][p[1]] = record[p[0]];
  if (truth(record[@"companyName"]))
    r[@"company"] = record[@"companyName"];
  if (!truth(r[@"name"][@"first"]) && !truth(r[@"name"][@"last"]) &&
      truth(r[@"company"]))
    r[@"cardKind"] = @"company";
  if (truth(record[@"jobTitle"]))
    r[@"jobTitle"] = record[@"jobTitle"];
  for (NSArray *p in
       @[ @[ @"businessPhones", @"work" ], @[ @"homePhones", @"home" ] ]) {
    Obj phones = record[p[0]];
    require(none(phones) || arr(phones), @"Invalid phone collection");
    if (arr(phones))
      for (Obj value in phones)
        [r[@"phones"] addObject:@{@"label" : p[1], @"value" : value}];
  }
  if (truth(record[@"mobilePhone"]))
    [r[@"phones"]
        addObject:@{@"label" : @"mobile", @"value" : record[@"mobilePhone"]}];
  require(none(record[@"emailAddresses"]) || arr(record[@"emailAddresses"]),
          @"Invalid email collection");
  if (arr(record[@"emailAddresses"]))
    for (Obj e in record[@"emailAddresses"]) {
      known(e, @[ @"name", @"address" ]);
      required(e, @[ @"address" ]);
      [r[@"emails"] addObject:@{
        @"address" : e[@"address"],
        @"label" : truth(e[@"name"]) ? e[@"name"] : @""
      }];
    }
  for (NSString *k in @[
         @"primaryEmailAddress", @"secondaryEmailAddress",
         @"tertiaryEmailAddress"
       ])
    if (meaningful(record[k])) {
      Obj alias = record[k];
      known(alias, @[ @"name", @"address" ]);
      required(alias, @[ @"address" ]);
      bool match = false;
      for (Obj e in r[@"emails"])
        if (eq(e[@"address"], alias[@"address"]) &&
            (!truth(alias[@"name"]) || eq(e[@"label"], alias[@"name"])))
          match = true;
      require(match, @"Email alias differs from fetched emailAddresses",
              @"unsupported-field");
    }
  for (NSArray *p in @[
         @[ @"homeAddress", @"home" ], @[ @"businessAddress", @"business" ],
         @[ @"otherAddress", @"other" ]
       ])
    if (meaningful(record[p[0]])) {
      Obj a = record[p[0]];
      known(a, words(@"street city state postalCode countryOrRegion"));
      auto converted = dict();
      converted[@"label"] = p[1];
      for (NSArray *m in @[
             @[ @"street", @"street" ], @[ @"city", @"city" ],
             @[ @"state", @"region" ], @[ @"postalCode", @"postal" ],
             @[ @"countryOrRegion", @"country" ]
           ])
        if (truth(a[m[0]]))
          converted[m[1]] = a[m[0]];
      [r[@"addresses"] addObject:converted];
    }
  if (truth(record[@"businessHomePage"]))
    r[@"urls"] = @[ record[@"businessHomePage"] ];
  if (truth(record[@"birthday"]))
    r[@"birthday"] = anniversary(record[@"birthday"]);
  auto phonetic = dict();
  for (NSString *k in @[ @"yomiCompanyName", @"yomiGivenName", @"yomiSurname" ])
    if (truth(record[k]))
      phonetic[k] = record[k];
  if (phonetic.count)
    r[@"details"][@"phoneticName"] = phonetic;
  return r;
}
Obj graphEvent(Obj record) {
  required(record, @[ @"id", @"isCancelled" ]);
  require(boolean(record[@"isCancelled"]), @"Missing cancellation state");
  if (isTrue(record[@"isCancelled"]))
    return nil;
  required(
      record,
      words(
          @"subject start end isAllDay isReminderOn type body hasAttachments"));
  known(record,
        [graphEventFields() arrayByAddingObjectsFromArray:graphUnsupported()],
        meta());
  unsupported(record);
  require(contains(@[ @"singleInstance", @"occurrence", @"exception" ],
                   record[@"type"]),
          @"Unexpanded calendar master", @"incomplete-detail");
  Obj r = [@{
    @"fetched" : @YES,
    @"id" : record[@"id"],
    @"kind" : @"event",
    @"title" : record[@"subject"],
    @"start" : timestamp(record[@"start"]),
    @"end" : timestamp(record[@"end"]),
    @"sourceZone" : @"UTC",
    @"allDay" : record[@"isAllDay"],
    @"reminderEnabled" : record[@"isReminderOn"],
    @"body" : plainBody(record[@"body"]),
    @"details" : details(record, @{
      @"organizer" : @"organizer",
      @"attendees" : @"attendees",
      @"showAs" : @"showAs",
      @"sensitivity" : @"sensitivity",
      @"categories" : @"categories",
      @"importance" : @"importance"
    })
  } mutableCopy];
  r[@"details"][@"sourceZone"] = @{
    @"start" : record[@"start"][@"timeZone"],
    @"end" : record[@"end"][@"timeZone"],
    @"originalStart" : get(record, @"originalStartTimeZone", null()),
    @"originalEnd" : get(record, @"originalEndTimeZone", null())
  };
  auto response = dict();
  for (NSString *k in words(@"responseStatus responseRequested isOrganizer "
                            @"hideAttendees allowNewTimeProposals"))
    if (has(record, k))
      response[k] = record[k];
  if (response.count)
    r[@"details"][@"response"] = response;
  require(!truth(record[@"isDraft"]), @"Draft calendar item unsupported",
          @"unsupported-field");
  auto meeting = dict();
  for (NSString *k in words(@"onlineMeeting onlineMeetingUrl "
                            @"onlineMeetingProvider isOnlineMeeting webLink"))
    if (meaningful(record[k]))
      meeting[k] = record[k];
  if (meeting.count)
    r[@"details"][@"onlineMeeting"] = meeting;
  Obj location = truth(record[@"location"]) ? record[@"location"] : @{};
  require(obj(location), @"Invalid event location");
  if (truth(location[@"displayName"]))
    r[@"location"] = location[@"displayName"];
  if (meaningful(location) || meaningful(record[@"locations"]))
    r[@"details"][@"location"] = @{
      @"location" : location,
      @"locations" : get(record, @"locations", null())
    };
  if (isTrue(r[@"allDay"])) {
    NSString *original = truth(record[@"originalStartTimeZone"])
                             ? record[@"originalStartTimeZone"]
                             : record[@"start"][@"timeZone"];
    NSString *endOriginal = truth(record[@"originalEndTimeZone"])
                                ? record[@"originalEndTimeZone"]
                                : original;
    require(eq(original, endOriginal), @"All-day source zone changes",
            @"unsupported-field");
    for (NSString *k in @[ @"start", @"end" ]) {
      Time value = instant(r[k]);
      Time local =
          value +
          [zone(original)
              secondsFromGMTForDate:[NSDate
                                        dateWithTimeIntervalSince1970:value]];
      Civil c = civil(local);
      require(!c.hour && !c.minute && !c.second,
              @"All-day boundary is not source midnight");
      if (eq(k, @"start"))
        r[@"reminderBase"] = r[k];
      r[k] = dateISO(local, true);
    }
  }
  if (truth(r[@"reminderEnabled"])) {
    required(record, @[ @"reminderMinutesBeforeStart" ]);
    r[@"reminderMinutes"] = record[@"reminderMinutesBeforeStart"];
  }
  if (!eq(record[@"type"], @"singleInstance")) {
    required(record, @[ @"seriesMasterId", @"originalStart" ]);
    require(truth(record[@"seriesMasterId"]) && truth(record[@"originalStart"]),
            @"Occurrence identity incomplete", @"incomplete-detail");
    r[@"series"] = record[@"seriesMasterId"];
    r[@"originalStart"] = record[@"originalStart"];
    r[@"exceptionsComplete"] = @YES;
    r[@"details"][@"originalStart"] = record[@"originalStart"];
  }
  return r;
}
Obj graphTask(Obj record) {
  required(record, words(@"id title dueDateTime status importance isReminderOn "
                         @"body hasAttachments"));
  known(record,
        [graphTaskFields() arrayByAddingObjectsFromArray:graphUnsupported()],
        meta());
  unsupported(record);
  auto r = [@{
    @"fetched" : @YES,
    @"id" : record[@"id"],
    @"kind" : @"task",
    @"title" : record[@"title"],
    @"due" : record[@"dueDateTime"],
    @"status" : record[@"status"],
    @"importance" : record[@"importance"],
    @"reminderEnabled" : record[@"isReminderOn"],
    @"body" : plainBody(record[@"body"]),
    @"details" : details(record, @{
      @"startDateTime" : @"start",
      @"completedDateTime" : @"completedAt",
      @"categories" : @"categories",
      @"recurrence" : @"recurrence"
    })
  } mutableCopy];
  if (truth(r[@"reminderEnabled"]) && truth(record[@"reminderDateTime"]))
    r[@"reminderInstant"] = timestamp(record[@"reminderDateTime"]);
  return r;
}
NSString *Graph::url(NSString *path) {
  NSString *result =
      [path hasPrefix:@"https:"]
          ? path
          : format(@"%@/%@", auth.base,
                   [path stringByTrimmingCharactersInSet:
                             [NSCharacterSet
                                 characterSetWithCharactersInString:@"/"]]);
  NSURLComponents *b = [NSURLComponents componentsWithString:auth.base],
                  *u = [NSURLComponents componentsWithString:result];
  require(
      u && eq(u.scheme, b.scheme) && eq(u.host, b.host) && eq(u.port, b.port) &&
          [u.percentEncodedPath
              hasPrefix:[b.percentEncodedPath stringByAppendingString:@"/"]] &&
          !u.fragment && !u.user && !u.password,
      @"Graph pagination left the configured service", @"pagination");
  return result;
}
Response Graph::getResponse(NSString *path) {
  NSString *u = url(path);
  auto headers = [@{
    @"Authorization" : format(@"Bearer %@", auth.token()),
    @"Prefer" : @"IdType=\"ImmutableId\"",
    @"Accept" : @"application/json"
  } mutableCopy];
  Response r = request(@"GET", u, headers);
  if (r.status == 401) {
    headers[@"Authorization"] = format(@"Bearer %@", auth.token(true));
    r = request(@"GET", u, headers);
  }
  return r;
}
Obj Graph::read(NSString *path) { return jsonResponse(getResponse(path)); }
NSArray *Graph::all(NSString *path) {
  auto result = list();
  auto visited = [NSMutableSet set];
  while (truth(path)) {
    NSString *u = url(path);
    require(![visited containsObject:u], @"Graph pagination cycle",
            @"pagination");
    [visited addObject:u];
    pages++;
    require(visited.count <= pageLimit, @"Graph page sequence limit", @"limit");
    Obj page = read(u);
    require(arr(page[@"value"]), @"Graph page has no item array",
            @"pagination");
    [result addObjectsFromArray:page[@"value"]];
    items += [page[@"value"] count];
    require(items <= itemLimit, @"Graph item scan limit", @"limit");
    require(!has(page, @"@odata.deltaLink"),
            @"Delta responses are not complete snapshots", @"pagination");
    Obj next = page[@"@odata.nextLink"];
    require(none(next) || (str(next) && truth(next)), @"Invalid Graph nextLink",
            @"pagination");
    path = none(next) ? nil : next;
  }
  return result;
}
Obj Graph::series(NSString *identifier) {
  NSString *path =
      format(@"me/events/%@?%@", urlQuote(identifier), urlForm(@{
               @"$select" : @"id,cancelledOccurrences,exceptionOccurrences",
               @"$expand" : @"exceptionOccurrences"
             }));
  Obj expanded = read(path);
  require(eq(expanded[@"id"], identifier), @"Series identity changed",
          @"pagination");
  auto result = list();
  auto seen = [NSMutableSet set];
  auto visited = [NSMutableSet setWithObject:url(path)];
  Obj page = expanded, values = get(expanded, @"exceptionOccurrences", @[]),
      next = expanded[@"exceptionOccurrences@odata.nextLink"];
  for (;;) {
    require(arr(values), @"Series exception page has no item array",
            @"pagination");
    require(!has(page, @"@odata.deltaLink"),
            @"Delta responses are not complete snapshots", @"pagination");
    pages++;
    require(visited.count <= pageLimit, @"Graph series page sequence limit",
            @"limit");
    items += [values count];
    require(items <= itemLimit, @"Graph item scan limit", @"limit");
    for (Obj change in values) {
      require(obj(change) && str(change[@"id"]) && [change[@"id"] length],
              @"Series exception identity missing", @"pagination");
      require(![seen containsObject:change[@"id"]],
              @"Duplicate Graph series exception ID", @"pagination");
      [seen addObject:change[@"id"]];
      [result addObject:change];
    }
    require(none(next) || (str(next) && truth(next)),
            @"Invalid Graph series nextLink", @"pagination");
    if (none(next))
      return @[ result, get(expanded, @"cancelledOccurrences", @[]) ];
    NSString *u = url(next);
    require(![visited containsObject:u], @"Graph series pagination cycle",
            @"pagination");
    [visited addObject:u];
    require(visited.count <= pageLimit, @"Graph series page sequence limit",
            @"limit");
    page = read(u);
    require(!has(page, @"id") || eq(page[@"id"], identifier),
            @"Series identity changed across pages", @"pagination");
    values = page[@"value"];
    next = page[@"@odata.nextLink"];
  }
}
Obj Graph::discover() {
  Obj me = read(@"me?$select=id,displayName,userPrincipalName");
  required(me, @[ @"id" ]);
  auth.bind(me[@"id"]);
  auto contacts = [NSMutableArray arrayWithObject:@{
    @"id" : @"default",
    @"displayName" : @"Default Contacts"
  }];
  auto queue = list();
  if (contains(apps, @"names"))
    [queue addObject:@"me/contactFolders"];
  auto seen = [NSMutableSet set];
  while (queue.count) {
    NSString *p = queue[0];
    [queue removeObjectAtIndex:0];
    for (Obj folder in all(p)) {
      required(folder, @[ @"id" ]);
      NSString *i = string(folder[@"id"]);
      require(![seen containsObject:i], @"Contact folder cycle", @"pagination");
      [seen addObject:i];
      [contacts addObject:folder];
      [queue
          addObject:format(@"me/contactFolders/%@/childFolders", urlQuote(i))];
    }
  }
  auto c = dict();
  if (contains(apps, @"names"))
    c[@"names"] = contacts;
  if (contains(apps, @"dates"))
    c[@"dates"] = all(@"me/calendars");
  if (contains(apps, @"todos"))
    c[@"todos"] = all(@"me/todo/lists");
  return @{
    @"provider" : @"graph",
    @"account" : config[@"account"],
    @"user" : me,
    @"collections" : c,
    @"permissions" :
        @"Delegated selected-source scopes; data requests GET only",
    @"fieldScope" :
        @"declared standard fields; unknown hidden extensions are outside scope"
  };
}
Obj Graph::detail(NSString *app, NSString *path) {
  Obj record;
  try {
    record = read(path);
  } catch (const Error &e) {
    if (e.httpStatus == 404)
      throw Error(@"Record no longer available during detail read",
                  @"missing-record");
    throw;
  }
  required(record, @[ @"id" ]);
  if (eq(app, @"dates") && isTrue(record[@"isCancelled"]))
    return record;
  auto missing = list();
  for (NSString *k in graphNullable(app))
    if (!has(record, k))
      [missing addObject:k];
  if (missing.count) {
    Obj selected = read(
        format(@"%@?%@", path, urlForm(@{
                 @"$select" :
                     [[@[ @"id" ] arrayByAddingObjectsFromArray:sorted(missing)]
                         componentsJoinedByString:@","]
               })));
    require(eq(selected[@"id"], record[@"id"]),
            @"Record changed during selected detail read",
            @"incomplete-detail");
    for (NSString *k in missing) {
      record[k] = get(selected, k, null());
      if (eq(k, @"body") && none(record[k]))
        record[k] = @{@"contentType" : @"text", @"content" : @""};
    }
  }
  for (NSString *identifier in get(get(config, @"extensionIds", @{}), app,
                                   @[])) {
    NSString *expression =
        format(@"extensions($filter=id eq '%@')",
               [identifier stringByReplacingOccurrencesOfString:@"'"
                                                     withString:@"''"]);
    Obj expanded =
        read(format(@"%@?%@", path, urlForm(@{@"$expand" : expression})));
    require(eq(expanded[@"id"], record[@"id"]),
            @"Record identity changed during extension read",
            @"incomplete-detail");
    if (!record[@"extensions"])
      record[@"extensions"] = list();
    require(arr(record[@"extensions"]), @"Invalid extension collection",
            @"incomplete-detail");
    [record[@"extensions"] addObjectsFromArray:arr(expanded[@"extensions"])
                                                   ? expanded[@"extensions"]
                                                   : @[ @{
                                                       @"id" : identifier,
                                                       @"unavailable" : @YES
                                                     } ]];
  }
  if (eq(app, @"names")) {
    try {
      Response image =
          getResponse([path stringByAppendingString:@"/photo/$value"]);
      if (image.status != 200 && image.status != 404)
        throw Error(
            format(@"Contact photo lookup HTTP status %d", image.status),
            (image.status == 401 || image.status == 403) ? @"login-required"
                                                         : @"http",
            image.status);
      if (image.status == 200)
        record[@"_ubxPhotoBytes"] = image.data;
    } catch (const Error &e) {
      if (!contains(@[ @"limit", @"protocol" ], e.code))
        throw;
      record[@"_ubxPhotoError"] = [NSString stringWithUTF8String:e.what()];
    }
  }
  if (eq(app, @"todos"))
    for (NSString *k in @[ @"checklistItems", @"linkedResources" ])
      record[k] = all(format(@"%@/%@", path, k));
  return record;
}
Obj Graph::fetch(Obj selection) {
  Obj me = read(@"me?$select=id");
  required(me, @[ @"id" ]);
  auth.bind(me[@"id"]);
  auto records = dict();
  auto skipped = list(), fields = list();
  for (NSString *app in selection[@"applications"])
    records[app] = list();
  for (NSString *app in selection[@"applications"]) {
    auto seen = dict();
    for (NSString *collection in config[@"collections"][app]) {
      NSString *encoded = urlQuote(collection);
      NSString *path =
          eq(app, @"names")
              ? (eq(collection, @"default")
                     ? @"me/contacts"
                     : format(@"me/contactFolders/%@/contacts", encoded))
          : eq(app, @"dates")
              ? (eq(collection, @"default")
                     ? @"me/calendar/events"
                     : format(@"me/calendars/%@/events", encoded))
              : format(@"me/todo/lists/%@/tasks", encoded);
      NSArray *listed = all(path);
      auto listedIDs = [NSMutableSet set];
      for (Obj listedItem in listed) {
        NSString *identifier = nil;
        try {
          required(listedItem, @[ @"id" ]);
          require(str(listedItem[@"id"]) && [listedItem[@"id"] length],
                  @"Invalid Graph record ID");
          identifier = listedItem[@"id"];
        } catch (const Error &e) {
          skip(skipped, app, nil, e);
          continue;
        }
        require(![listedIDs containsObject:identifier],
                @"Duplicate Graph ID in a collection page sequence",
                @"pagination");
        [listedIDs addObject:identifier];
        NSString *base = eq(app, @"dates")
                             ? @"me/events"
                             : [path componentsSeparatedByString:@"?"][0];
        Obj mapped = nil;
        try {
          Obj raw = detail(app, format(@"%@/%@", base, urlQuote(identifier)));
          require(eq(raw[@"id"], identifier),
                  @"Record identity changed during detail read",
                  @"incomplete-detail");
          NSData *image = raw[@"_ubxPhotoBytes"];
          NSString *photoError = raw[@"_ubxPhotoError"];
          [raw removeObjectForKey:@"_ubxPhotoBytes"];
          [raw removeObjectForKey:@"_ubxPhotoError"];
          if (photoError)
            Fields(app, identifier, fields).changed(@"photo", photoError);
          mapped = graphProjection(raw, app, fields, selection);
          if (image) {
            try {
              mapped[@"photo"] = photo(image);
              Fields(app, identifier, fields)
                  .changed(@"photo",
                           @"Auto-oriented, reduced to 96 x 96, dithered to "
                           @"monochrome in contact notes",
                           @"converted");
            } catch (const Error &e) {
              if (eq(e.code, @"capability"))
                throw;
              Fields(app, identifier, fields)
                  .changed(@"photo", [NSString stringWithUTF8String:e.what()]);
            }
          }
          if (eq(app, @"dates") && eq(raw[@"type"], @"seriesMaster")) {
            NSArray *expanded = series(identifier);
            mapped[@"exceptions"] = list();
            NSArray *changes = expanded[0];
            for (NSUInteger i = 0; i < changes.count; i++) {
              Obj change = changes[i];
              try {
                Obj changed = detail(
                    @"dates", format(@"me/events/%@", urlQuote(change[@"id"])));
                require(eq(changed[@"id"], change[@"id"]) &&
                            (!truth(changed[@"seriesMasterId"]) ||
                             eq(changed[@"seriesMasterId"], identifier)),
                        @"Series exception identity changed", @"pagination");
                Obj projected =
                    graphProjection(changed, @"dates", fields, selection);
                [mapped[@"exceptions"] addObject:@{
                  @"originalStart" : get(changed, @"originalStart", null()),
                  @"record" : projected
                }];
              } catch (const Error &e) {
                Fields(app, identifier, fields)
                    .failed(format(@"exceptions[%lu]/%@", (unsigned long)i,
                                   change[@"id"]),
                            e);
                markIncompleteSeries(mapped, format(@"exceptions[%lu]", (unsigned long)i),
                                     change[@"id"], change[@"originalStart"]);
              }
            }
            mapped[@"cancelledOccurrences"] = expanded[1];
          }
        } catch (const Error &e) {
          skip(skipped, app, identifier, e);
          continue;
        }
        if (seen[identifier])
          require(eq(seen[identifier], mapped),
                  @"Source changed while reading selected collections",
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
    @"identity" : @{@"service":auth.base,@"mailbox":me[@"id"]},
    @"provider" : @"graph",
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
