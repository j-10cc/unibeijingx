// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Source.h"
namespace ubx {
static bool noNul(NSString *s) {
  for (NSUInteger i = 0; i < s.length; i++)
    if (![s characterAtIndex:i])
      return false;
  return true;
}
Obj validateProfile(Obj p, bool fetching) {
  require(
      obj(p) && eq(p[@"schema"], @"ubx.online-profile/1") &&
          keys(p, words(@"schema applications zone zoneConfirmed birthdayMode "
                        @"calendarRange calendarScope sources")),
      @"Expected an online profile without embedded credentials", @"profile");
  Obj apps = p[@"applications"];
  require(arr(apps) && [apps count] &&
              [NSSet setWithArray:apps].count == [apps count] &&
              [[NSSet setWithArray:apps] isSubsetOfSet:[NSSet setWithArray:@[
                                           @"names", @"dates", @"todos"
                                         ]]],
          @"Choose target applications", @"profile");
  zone(p[@"zone"]);
  require(isTrue(p[@"zoneConfirmed"]),
          @"Confirm Newton time zone before projection", @"profile");
  require(contains(@[ @"contacts", @"calendar" ], p[@"birthdayMode"]),
          @"Choose one birthday delivery route", @"profile");
  require(eq(get(p, @"calendarScope", @"all"), @"all"),
          @"Online calendar scope is all history and future", @"profile");
  Obj sources = p[@"sources"];
  require(arr(sources) && [sources count], @"Choose at least one source",
          @"profile");
  auto seen = [NSMutableSet set];
  auto selected = dict();
  for (NSString *app in apps)
    selected[app] = @0;
  for (Obj s in sources) {
    require(obj(s) && contains(@[ @"graph", @"ews" ], s[@"provider"]),
            @"Unknown source provider", @"profile");
    bool graph = eq(s[@"provider"], @"graph");
    require(keys(s, graph ? words(@"provider account collections cloud tenant "
                                  @"clientId taskExtensionsReadConsent "
                                  @"loginMode fieldScope extensionIds")
                          : words(@"provider account collections endpoint "
                                  @"mailbox auth username version")),
            @"Unknown source option or inline credential", @"profile");
    Obj account = s[@"account"];
    require(str(account) && [account length] > 0 && chars(account) <= 128 &&
                noNul(account),
            @"Source configuration account ID required", @"profile");
    NSArray *k = @[ s[@"provider"], account ];
    require(![seen containsObject:k], @"Duplicate source configuration",
            @"profile");
    [seen addObject:k];
    if (graph) {
      GraphAuth auth(s, apps);
      require(
          contains(@[ @"pkce", @"device-code" ], get(s, @"loginMode", @"pkce")),
          @"Unknown Graph login mode", @"profile");
      require(eq(get(s, @"fieldScope", @"declared"), @"declared"),
              @"Graph supports only the declared standard-field scope",
              @"profile");
      Obj extensions = get(s, @"extensionIds", @{});
      require(keys(extensions, apps),
              @"Known extension IDs must be explicit per-application lists",
              @"profile");
      for (Obj list in [extensions allValues]) {
        require(arr(list) && [NSSet setWithArray:list].count == [list count],
                @"Known extension IDs must be explicit per-application lists",
                @"profile");
        for (Obj i in list)
          require(str(i) && [i length] && chars(i) <= 1024,
                  @"Known extension IDs must be explicit per-application lists",
                  @"profile");
      }
      require(
          !truth(extensions[@"todos"]) ||
              isTrue(s[@"taskExtensionsReadConsent"]),
          @"Known To Do extensions require explicit Tasks.ReadWrite consent",
          @"permission");
      require(!has(s, @"taskExtensionsReadConsent") ||
                  boolean(s[@"taskExtensionsReadConsent"]),
              @"Task extension permission consent must be explicit Boolean",
              @"profile");
    } else {
      https(get(s, @"endpoint", @""));
      require(
          contains(@[ @"basic", @"ntlm", @"kerberos", @"oauth" ], s[@"auth"]),
          @"Choose EWS authentication", @"profile");
      require(str(s[@"mailbox"]) &&
                  [s[@"mailbox"] rangeOfString:@"@"].location != NSNotFound,
              @"EWS mailbox required", @"profile");
      if (contains(@[ @"basic", @"ntlm" ], s[@"auth"]))
        require(str(s[@"username"]) && [s[@"username"] length],
                @"EWS login username required", @"profile");
    }
    Obj collections = s[@"collections"];
    if (!fetching && none(collections))
      continue;
    require(keys(collections, apps, true),
            @"Explicit collections for every selected application required",
            @"profile");
    for (NSString *app in apps) {
      Obj ids = collections[app];
      require(arr(ids) && [NSSet setWithArray:ids].count == [ids count],
              @"Collection IDs must be an explicit unique list", @"profile");
      for (Obj i in ids)
        require(str(i) && [i length] && chars(i) <= 4096,
                @"Collection IDs must be an explicit unique list", @"profile");
      selected[app] = @([selected[app] unsignedLongLongValue] + [ids count]);
    }
  }
  if (fetching)
    for (NSString *app in apps)
      require([selected[app] longLongValue] > 0,
              @"An application has no selected source collections; discovery "
              @"failure is not empty data",
              @"profile");
  return @{
    @"applications" : apps,
    @"zone" : p[@"zone"],
    @"calendarScope" : @"all"
  };
}
Obj canonical(Obj p) {
  auto r = dict();
  for (NSString *k in
       @[ @"applications", @"zone", @"zoneConfirmed", @"birthdayMode" ])
    if (has(p, k))
      r[k] = p[k];
  r[@"schema"] = @"ubx.online-snapshot/1";
  r[@"complete"] = @YES;
  r[@"calendarScope"] = @"all";
  return r;
}
static Obj ensure(Obj p, NSString *k) {
  if (!obj(p[k]))
    p[k] = dict();
  return p[k];
}
Obj preflight(Obj profile, Obj original, NSUInteger recordBytes) {
  Obj source = copy(original);
  Obj apps = profile[@"applications"];
  require(obj(source[@"records"]) && keys(source[@"records"], apps, true),
          @"Incomplete application record lists", @"pagination");
  for (Obj v in [source[@"records"] allValues])
    require(arr(v), @"Incomplete application record lists", @"pagination");
  Obj empty = copy(source);
  auto records = dict();
  for (NSString *app in apps)
    records[app] = list();
  empty[@"records"] = records;
  [empty removeObjectForKey:@"skipped"];
  [empty removeObjectForKey:@"fields"];
  Obj base = canonical(profile);
  base[@"sources"] = @[ empty ];
  buildSnapshot(base);
  if (!source[@"fields"])
    source[@"fields"] = list();
  NSMutableArray *fields = source[@"fields"];
  require(arr(fields), @"Invalid field report", @"pagination");
  for (NSString *app in apps) {
    auto accepted = list();
    auto valid = [&](Obj record) {
      Obj one = copy(empty), m = copy(base);
      auto perApp = dict();
      for (NSString *a in apps)
        perApp[a] = eq(a, app) ? (Obj) @[ record ] : (Obj) @[];
      one[@"records"] = perApp;
      m[@"sources"] = @[ one ];
      buildSnapshot(m);if(recordBytes)encode(projectNativeRecord(record,app,profile),2,recordBytes,ordinaryNodes);
    };
    std::function<Obj(Obj, bool)> fit = [&](Obj record, bool nested) -> Obj {
      Fields f(app, get(record, @"id"), fields);
      Obj core = @{
        @"contact" : @[ @"name", @"cardKind", @"company" ],
        @"event" : @[
          @"title", @"start", @"end", @"sourceZone", @"endZone", @"allDay"
        ],
        @"task" : @[ @"title", @"due", @"status", @"importance" ]
      }[record[@"kind"]];
      need(core, @"unknown record kind");
      Obj fitted = dict();
      for (NSString *k in
           [@[ @"id", @"fetched", @"kind" ] arrayByAddingObjectsFromArray:core])
        if (has(record, k))
          fitted[k] = copy(record[k]);
      if (contains(@[ @"dates", @"todos" ], app))
        fitted[@"reminderEnabled"] = @NO;
      try {
        valid(fitted);
      } catch (const Error &) {
        // An invalid occurrence must not be invented on the import day.
        // Let its parent retain the series as readable, unscheduled detail.
        if (nested)
          throw;
        auto originals = dict();
        for (NSString *k in core)
          if (!contains(@[ @"title", @"name" ], k))
            originals[k] = get(fitted, k, null());
        NSString *date = today(profile[@"zone"]);
        if (eq(app, @"dates")) {
          fitted[@"start"] = date;
          fitted[@"end"] = isTrue(fitted[@"allDay"])
                               ? dateISO(parseISO(date).wall + 86400, true)
                               : date;
          if (!isTrue(fitted[@"allDay"])) {
            fitted[@"start"] = [date stringByAppendingString:@"T09:00"];
            fitted[@"end"] = [date stringByAppendingString:@"T10:00"];
            fitted[@"sourceZone"] = profile[@"zone"];
            fitted[@"endZone"] = profile[@"zone"];
          }
        }
        if (eq(app, @"todos"))
          fitted[@"due"] = date;
        if (eq(app, @"names")) {
          fitted[@"name"] = [@{@"last" : @"未命名联系人"} mutableCopy];
          fitted[@"cardKind"] = @"person";
          [fitted removeObjectForKey:@"company"];
        }
        ensure(ensure(record, @"details"),
               @"sourceFields")[@"originalPlacement"] = originals;
        f.changed(@"placement",
                  @"Invalid native placement; entry shown on import day and "
                  @"original fields retained in detail",
                  @"fallback");
        valid(fitted);
      }
      auto preserve = [&](NSString *k, Obj value) {
        ensure(ensure(record, @"details"), @"sourceFields")[k] = value;
      };
      auto retainRule = [&](NSString *k, Obj value) {
        preserve(k, value);
        Obj trial = copy(fitted);
        ensure(ensure(trial, @"details"), @"sourceFields")[k] = value;
        try {
          valid(trial);
        } catch (const Error &) {
          NSString *s = jsonText(value);
          Obj best = nil;
          NSInteger low = 0, high = std::min(s.length, NSUInteger(1024));
          while (low <= high) {
            NSInteger mid = (low + high) / 2;
            Obj shortened = copy(fitted);
            ensure(ensure(shortened, @"details"), @"sourceFields")[k] = prefix(s, mid);
            try { valid(shortened); best = shortened; low = mid + 1; }
            catch (const Error &) { high = mid - 1; }
          }
          if (!best) {
            f.changed([@"details." stringByAppendingString:k],
                      @"Native detail budget exhausted; source field reported but not scheduled");
            return;
          }
          trial = best;
          f.changed([@"details." stringByAppendingString:k],
                    @"Source rule summarized to fit native notes",
                    @"converted");
        }
        fitted = trial;
      };
      if (has(record, @"recurrence") && !nested) {
        try {
          need(!truth(get(get(get(record, @"details", @{}), @"sourceFields", @{}),
                          @"unresolvedOccurrences")),
               @"occurrence details are incomplete; native recurrence disabled");
          Obj rule = record[@"recurrence"];
          if (obj(rule) && obj(rule[@"range"]) &&
              !has(rule[@"range"], @"recurrenceTimeZone"))
            rule[@"range"][@"recurrenceTimeZone"] =
                sourceZoneForRule(record, profile[@"zone"]);
          Obj trial = copy(fitted);
          trial[@"recurrence"] = rule;
          bool changed = false;
          if (truth(rule))
            changed = seriesProject(record, profile[@"zone"]).changed;
          valid(trial);
          fitted = trial;
          if (changed) {
            f.changed(@"recurrence",
                      @"Rule, stop date and occurrence identities projected "
                      @"together into Newton timezone",
                      @"converted");
            retainRule(@"sourceRecurrence", rule);
          }
        } catch (const Error &e) {
          f.failed(@"recurrence", e);
          retainRule(@"recurrence", record[@"recurrence"]);
        }
      }
      auto disableRule = [&]() {
        // A missing modifier must not resurrect its ordinary occurrence.
        // Retain one readable series, rather than inventing a replacement date.
        for (NSString *key in @[ @"recurrence", @"exceptions", @"deletedDates", @"cancelledOccurrences" ])
          [fitted removeObjectForKey:key];
        Obj existing = ensure(ensure(fitted, @"details"), @"sourceFields");
        [existing removeObjectForKey:@"sourceRecurrence"];
        retainRule(@"recurrence", record[@"recurrence"]);
        auto changes = dict();
        for (NSString *key in @[ @"exceptions", @"deletedDates", @"cancelledOccurrences" ])
          if (has(record, key))
            changes[key] = record[key];
        retainRule(@"recurrenceExceptions", changes);
        f.changed(@"recurrence",
                  @"Native recurrence disabled because an occurrence cannot be represented accurately; source rule and changes retained as readable detail",
                  @"fallback");
      };
      for (NSString *k in
           @[ @"exceptions", @"deletedDates", @"cancelledOccurrences" ]) {
        if (!has(record, k))
          continue;
        Obj values = record[k];
        if (nested || !truth(fitted[@"recurrence"])) {
          if (truth(values)) {
            f.changed(
                k, @"No usable parent recurrence; retained as readable detail",
                @"converted");
            preserve(k, values);
          }
          continue;
        }
        if (!arr(values)) {
          f.changed(k, @"Invalid occurrence collection; native recurrence disabled");
          preserve(k, values);
          disableRule();
          continue;
        }
        fitted[k] = list();
        for (NSUInteger i = 0; i < [values count]; i++) {
          Obj value = values[i];
          NSString *path = format(@"%@[%lu]", k, (unsigned long)i);
          try {
            Obj member = value;
            if (eq(k, @"exceptions")) {
              require(obj(value) && obj(value[@"record"]),
                      @"Invalid modified occurrence");
              member = copy(value);
              Obj placement = get(get(value[@"record"], @"details", @{}), @"sourceFields", @{});
              need(!truth(placement[@"originalPlacement"]) &&
                       !has(placement, @"start") && !has(placement, @"end") &&
                       !has(placement, @"Start") && !has(placement, @"End"),
                   @"modified occurrence has an uncertain source placement");
              member[@"record"] = fit(value[@"record"], true);
            }
            Obj trial = copy(fitted);
            [trial[k] addObject:member];
            valid(trial);
            fitted = trial;
          } catch (const Error &e) {
            f.failed(path, e);
            preserve(path, value);
            disableRule();
            break;
          }
        }
      }
      if (nested && truth(record[@"recurrence"])) {
        f.changed(@"recurrence",
                  @"Nested recurrence retained as readable detail",
                  @"converted");
        preserve(@"recurrence", record[@"recurrence"]);
      }
      auto reminder = dict();
      for (NSString *k in @[
             @"reminderEnabled", @"reminderBase", @"reminderMinutes",
             @"reminderInstant"
           ])
        if (has(record, k))
          reminder[k] = record[k];
      if (reminder.count) {
        Obj trial = copy(fitted);
        [trial addEntriesFromDictionary:reminder];
        try {
          valid(trial);
          fitted = trial;
        } catch (const Error &) {
          f.changed(@"reminder", @"Unsupported native field; entry retained");
          preserve(@"reminder", reminder);
        }
      }
      for (NSString *k in record) {
        Obj value = record[k];
        if ((has(fitted, k) && !eq(k, @"details")) ||
            contains(
                @[
                  @"recurrence", @"exceptions", @"deletedDates",
                  @"cancelledOccurrences", @"reminderEnabled", @"reminderBase",
                  @"reminderMinutes", @"reminderInstant"
                ],
                k))
          continue;
        auto members = list();
        if (obj(value) && eq(k, @"details")) {
          for (NSString *key in value)
            [members addObject:@[ key, value[key] ]];
        } else if (arr(value)) {
          for (NSUInteger i = 0; i < [value count]; i++)
            [members addObject:@[ @(i), value[i] ]];
        } else
          [members addObject:@[ null(), value ]];
        for (NSArray *p in members) {
          Obj index = p[0], member = p[1], trial = copy(fitted);
          if (none(index))
            trial[k] = member;
          else if (eq(k, @"details"))
            ensure(trial, k)[index] = member;
          else {
            if (!trial[k])
              trial[k] = list();
            [trial[k] addObject:member];
          }
          try {
            valid(trial);
            fitted = trial;
          } catch (const Error &) {
            if (eq(k, @"body") && obj(member) && str(member[@"text"])) {
              NSString *s = member[@"text"];
              long long low = 0, high = s.length;
              Obj best = nil;
              while (low <= high) {
                long long mid = (low + high) / 2;
                Obj shortRecord = copy(fitted);
                shortRecord[@"body"] =
                    @{@"type" : @"text", @"text" : [s substringToIndex:mid]};
                try {
                  valid(shortRecord);
                  best = shortRecord;
                  low = mid + 1;
                } catch (const Error &) {
                  high = mid - 1;
                }
              }
              if (best) {
                fitted = best;
                f.changed(@"body",
                          @"Body shortened to fit native notes; entry and "
                          @"remaining body retained",
                          @"converted");
                continue;
              }
            }
            f.changed(none(index) ? k : format(@"%@[%@]", k, index),
                      @"Unsupported field or native field limit; other fields "
                      @"retained");
          }
        }
      }
      return fitted;
    };
    for (Obj r in source[@"records"][app]){
      [accepted addObject:fit(r, false)];if(eq(app,@"names"))fitMemberReport(r[@"id"],fields);
    }
    source[@"records"][app] = accepted;
  }
  return source;
}
static Obj selectedSource(Obj profile, Obj account) {
  Obj found = nil;
  for (Obj c in profile[@"sources"])
    if (eq(c[@"account"], account)) {
      require(!found, @"Choose an unambiguous source account ID", @"profile");
      found = c;
    }
  require(found, @"Choose an unambiguous source account ID", @"profile");
  return found;
}
static Obj fetchSource(Obj config, NSArray *apps, Obj selection) {
  if (eq(config[@"provider"], @"graph"))
    return Graph(config, apps).fetch(selection);
  return EWS(config, apps).fetch(selection);
}
static Obj collectionConfig(Obj config,NSString *app,NSString *collection){
  Obj c=copy(config);c[@"collections"]=@{app:@[collection]};
  if(eq(c[@"provider"],@"graph")&&c[@"extensionIds"])
    c[@"extensionIds"]=c[@"extensionIds"][app]?@{app:c[@"extensionIds"][app]}:@{};
  return c;
}
Obj fetchStandardSnapshot(Obj profile) {
  validateProfile(profile);
  Obj snapshot=canonical(profile);auto sources=list(),failures=list();
  // Read each selected provider collection once. Each
  // collection is fetched once; the file writer performs projection preflight.
  for(Obj config in profile[@"sources"])for(NSString *app in profile[@"applications"])
    for(NSString *collection in config[@"collections"][app]) {
      Obj c=collectionConfig(config,app,collection),p=copy(profile);
      p[@"applications"]=@[app];p[@"sources"]=@[c];
      try {Obj source=fetchSource(c,@[app],validateProfile(p));source[@"collection"]=collection;source[@"application"]=app;[sources addObject:source];}
      catch(const Error&e){[failures addObject:@{@"provider":config[@"provider"],@"account":config[@"account"],@"application":app,@"collection":collection,@"reason":[NSString stringWithUTF8String:e.what()]}];}
    }
  snapshot[@"sources"]=sources;snapshot[@"failures"]=failures;
  snapshot[@"complete"]=@(failures.count==0);return snapshot;
}
NSData *online(NSString *operation, NSData *input, NSString *notice) {
  Obj request = json(input);
  require(keys(request, @[ @"action", @"profile", @"account", @"secret" ]),
          @"Invalid online window request", @"profile");
  NSString *action = request[@"action"];
  Obj profile = request[@"profile"];
  require(contains(
              @[
                @"check", @"validate", @"discover", @"login", @"credentials",
                @"logout"
              ],
              action),
          @"Unknown online window action", @"profile");
  validateProfile(profile, false);
  Obj result = @{@"ok" : @YES};
  if (contains(@[ @"check", @"validate" ], action)) {
    if (eq(action, @"validate"))
      validateProfile(profile);
  } else {
    Obj config = selectedSource(profile, request[@"account"]);
    bool graph = eq(config[@"provider"], @"graph");
    if (eq(action, @"discover"))
      result = graph ? Graph(config, profile[@"applications"]).discover()
                     : EWS(config, profile[@"applications"]).discover();
    else if (eq(action, @"login")) {
      require(graph, @"Use EWS credentials instead", @"profile");
      Graph session(config, profile[@"applications"]);
      session.auth.login(notice, eq(get(config, @"loginMode", @"device-code"),
                                    @"device-code"));
      Obj me = session.read(@"me?$select=id");
      session.auth.bind(get(me, @"id"));
    } else if (eq(action, @"credentials")) {
      require(!graph && !eq(config[@"auth"], @"kerberos"),
              @"This source uses browser login or system Kerberos tickets",
              @"profile");
      Obj secret = request[@"secret"];
      require(str(secret) && [secret length], @"Enter an EWS credential",
              @"login-required");
      auto value = dict();
      for (NSString *k in @[ @"endpoint", @"mailbox", @"auth", @"username" ])
        value[k] = get(config, k, null());
      value[eq(config[@"auth"], @"oauth") ? @"access_token" : @"password"] =
          secret;
      keyPut(format(@"ews:%@", config[@"account"]), value);
    } else
      keyDelete(graph ? GraphAuth(config, @[]).key
                      : format(@"ews:%@", config[@"account"]));
  }
  return jsonData(result);
}
} // namespace ubx
