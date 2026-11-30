// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Date.h"
#include <algorithm>
namespace ubx {
NSString *nativeText(Obj value) {
  NSString *s = string(value);
  s = [[s stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
      stringByReplacingOccurrencesOfString:@"\r"
                                withString:@"\n"];
  s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@"\r"];
  need(s.length <= 4096, @"unsupported text/Unicode limit");
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    need(c && !(c >= 0xd800 && c <= 0xdfff) && c != 63232 && c != 63233,
         @"unsupported text/Unicode limit");
  }
  return s;
}
static Obj text(Obj value, NSString *cls = nil) {
  return T(nativeText(value), cls);
}
static NSArray *detailsKeys(NSString *kind) {
  if (eq(kind, @"contact"))
    return words(@"displayName fileAs middleName nickname initials suffix "
                 @"department office phoneticName assistant manager profession "
                 @"imAddresses children spouse categories sourceFields");
  if (eq(kind, @"event"))
    return words(@"organizer attendees response showAs sensitivity categories "
                 @"onlineMeeting importance sourceZone originalStart location "
                 @"sourceFields");
  return words(@"start completedAt categories recurrence sourceFields");
}
static Obj scalarDetails(Obj value, int depth = 0) {
  need(depth <= 12, @"source details depth");
  if (number(value) && !integer(value) && !boolean(value))
    need(std::isfinite([value doubleValue]), @"nonfinite source detail");
  if (none(value) || number(value))
    return value ?: null();
  if (str(value))
    return nativeText(value);
  if (arr(value)) {
    auto a = list();
    for (Obj v in value)
      [a addObject:scalarDetails(v, depth + 1)];
    return a;
  }
  need(obj(value), @"source detail type");
  auto d = dict();
  for (NSString *k in value)
    d[nativeText(k)] = scalarDetails(value[k], depth + 1);
  return d;
}
static NSString *note(Obj r, Obj extra = nil, bool task = false) {
  Obj details = get(r, @"details", @{});
  need(keys(details, detailsKeys(r[@"kind"])), @"undeclared source detail");
  auto d = (NSMutableDictionary *)scalarDetails(details);
  NSString *body = @"";
  if (!none(r[@"body"])) {
    need(keys(r[@"body"], @[ @"type", @"text" ], true) &&
             eq(r[@"body"][@"type"], @"text"),
         @"rich/unknown body unsupported");
    body = nativeText(r[@"body"][@"text"]);
  }
  [d addEntriesFromDictionary:extra ?: @{}];
  if (task && body.length) {
    d[@"body"] = body;
    body = @"";
  }
  if (d.count) {
    NSString *block =
        format(@"【在线来源详情 v1】\r%@\r【详情结束】", jsonText(d, true));
    body = format(@"%@%@", body.length ? format(@"%@\r\r", body) : @"", block);
  }
  return nativeText(body);
}
static Obj paragraph(NSString *s) {
  return A(@[ F(@[
    @[ @"viewStationery", S(@"para") ], @[ @"text", text(s) ],
    @[ @"styles", A(@[ I(s.length), I(12291) ]) ]
  ]) ]);
}
static Obj link(long long index) {
  return F(@[ @[ @"class", S(@"ubx.link") ], @[ @"target", I(index) ] ]);
}
static Obj item(NSString *kind, NSString *soup, Obj entry, long long index) {
  return F(@[
    @[ @"key", I(index) ], @[ @"kind", S(kind) ], @[ @"soup", T(soup) ],
    @[ @"entry", entry ], @[ @"source", F(@[ @[ @"id", I(index) ] ]) ]
  ]);
}
static Obj bundle(NSArray *records, NSArray *roots) {
  return F(@[
    @[ @"format", S(@"ubx.archive/3") ], @[ @"records", A(records) ],
    @[ @"roots", A(roots) ], @[ @"folders", F(@[]) ]
  ]);
}
static NSArray *allowed(NSString *kind) {
  if (eq(kind, @"contact"))
    return words(@"kind name cardKind company jobTitle phones emails addresses "
                 @"urls birthday anniversary body details photo");
  if (eq(kind, @"event"))
    return words(
        @"kind title start end sourceZone endZone allDay reminderEnabled "
        @"reminderBase reminderMinutes series originalStart exceptionsComplete "
        @"seriesMaster cancelled location body details recurrence exceptions "
        @"deletedDates cancelledOccurrences");
  if (eq(kind, @"task"))
    return words(
        @"kind title due status importance reminderEnabled reminderInstant "
        @"isComplete percentComplete unexpandedRegeneration body details");
  return nil;
}
Obj validateRecord(Obj r) {
  need(obj(r) && isTrue(r[@"fetched"]), @"record details incomplete");
  auto c = (NSMutableDictionary *)copy(r);
  [c removeObjectForKey:@"fetched"];
  [c removeObjectForKey:@"id"];
  need(allowed(c[@"kind"]) && keys(c, allowed(c[@"kind"])),
       @"unsupported/unmapped record fields");
  if (r[@"id"])
    need(str(r[@"id"]) && [r[@"id"] length], @"source ID");
  return c;
}
static void field(NSMutableArray *f, NSString *k, long long n, NSString *label,
                  Obj value) {
  [f addObject:@[ k, @(n), label, value ]];
}
struct Contact {
  __strong NSMutableArray *fields;
  __strong Obj entry;
  __strong NSMutableArray *annual;
  bool force;
};
static Contact contact(Obj r, NSString *mode) {
  Obj name = get(r, @"name", @{});
  NSString *card = get(r, @"cardKind", @"person");
  need(contains(@[ @"person", @"company" ], card) &&
           keys(name, @[ @"first", @"last", @"honorific" ]),
       @"contact name fields");
  need(eq(card, @"company") ? truth(r[@"company"])
                            : (truth(name[@"first"]) || truth(name[@"last"])),
       @"native contact name required");
  auto fields = list();
  field(fields, @"kind", 0, @"", card);
  Obj n = F(@[ @[ @"class", S(@"person") ] ]);
  for (NSString *k in name)
    setSlot(n, k, text(name[k]));
  Obj entry = F(@[
    @[ @"class", S(card) ], @[ @"name", n ], @[ @"cardType", I(1) ],
    @[ @"version", I(2) ]
  ]);
  for (NSString *k in name)
    field(fields, k, 0, @"", nativeText(name[k]));
  setSlot(entry, @"sorton",
          text(eq(card, @"company") ? sget(r, @"company")
                                    : format(@"%@ %@", sget(name, @"last"),
                                             sget(name, @"first")),
               @"name"));
  for (NSArray *p in
       @[ @[ @"company", @"company" ], @[ @"jobTitle", @"title" ] ])
    if (truth(r[p[0]])) {
      setSlot(entry, p[1], text(r[p[0]]));
      field(fields, p[1], 0, @"", nativeText(r[p[0]]));
    }
  NSDictionary *types = @{
    @"home" : @"homePhone",
    @"work" : @"workPhone",
    @"mobile" : @"mobilePhone",
    @"fax" : @"faxPhone",
    @"home_fax" : @"homefaxPhone",
    @"car" : @"carPhone",
    @"other" : @"phone"
  };
  auto phones = list();
  for (Obj p in array(get(r, @"phones", @[]))) {
    need(phones.count < 32 && keys(p, @[ @"label", @"value" ], true) &&
             types[p[@"label"]] && truth(p[@"value"]),
         @"phone fields/limit");
    [phones addObject:text(p[@"value"], types[p[@"label"]])];
    field(fields, @"phone", phones.count - 1, p[@"label"],
          nativeText(p[@"value"]));
  }
  if (phones.count)
    setSlot(entry, @"phones", A(phones));
  auto extra = dict();
  auto emails = list();
  for (Obj p in array(get(r, @"emails", @[]))) {
    need(emails.count < 32 && keys(p, @[ @"address", @"label" ]) &&
             truth(p[@"address"]),
         @"email fields/limit");
    [emails addObject:nativeText(p[@"address"])];
    field(fields, @"email", emails.count - 1, @"", emails.lastObject);
    if (p[@"label"])
      nativeText(p[@"label"]);
  }
  if (emails.count) {
    setSlot(entry, @"email", text(emails[0]));
    auto rest = list();
    for (NSUInteger i = 1; i < emails.count; i++)
      [rest addObject:F(@[ @[ @"email", text(emails[i]) ] ])];
    setSlot(entry, @"emailAddrs", A(rest));
    extra[@"emails"] = r[@"emails"];
  }
  auto addresses = list();
  NSArray *mapping = @[
    @[ @"street", @"address" ], @[ @"street2", @"address2" ],
    @[ @"city", @"city" ], @[ @"region", @"region" ],
    @[ @"postal", @"postal_code" ], @[ @"country", @"country" ]
  ];
  NSArray *all = array(get(r, @"addresses", @[]));
  for (NSUInteger i = 0; i < all.count; i++) {
    Obj p = all[i];
    need(i < 32 && keys(p,
                        @[
                          @"street", @"street2", @"city", @"region", @"postal",
                          @"country", @"label"
                        ]),
         @"address fields/limit");
    Obj a = F(@[]);
    for (NSArray *m in mapping)
      if (truth(p[m[0]])) {
        setSlot(a, m[1], text(p[m[0]]));
        field(fields, m[0], i, @"", nativeText(p[m[0]]));
      }
    need([a[@"v"] count] > 0, @"address fields/limit");
    if (!i) {
      for (NSArray *pair in a[@"v"])
        setSlot(entry, gbDecode(unhex(pair[0][@"v"])), pair[1]);
    } else
      [addresses addObject:a];
  }
  if (addresses.count)
    setSlot(entry, @"addresses", A(addresses));
  if (all.count)
    extra[@"addresses"] = all;
  auto urls = list();
  for (Obj u in array(get(r, @"urls", @[]))) {
    need(urls.count < 32 && truth(u), @"URL limit");
    [urls addObject:text(u)];
    field(fields, @"url", urls.count - 1, @"", nativeText(u));
  }
  if (urls.count)
    setSlot(entry, @"URLs", A(urls));
  auto annual = list();
  for (NSArray *p in
       @[ @[ @"birthday", @"bday" ], @[ @"anniversary", @"anniversary" ] ])
    if (!none(r[p[0]])) {
      long long m = day(r[p[0]]);
      setSlot(entry, p[1], I(m));
      field(fields, p[0], 0, @"", dateISO(epoch + m * 60, true));
      if (eq(mode, @"contacts"))
        [annual addObject:@[ p[1], @(m) ]];
    }
  NSString *notes = note(r, extra);
  if (notes.length) {
    setSlot(entry, @"notes", paragraph(notes));
    field(fields, @"notes", 0, @"", notes);
  }
  if (truth(r[@"photo"])) {
    Obj image = r[@"photo"];
    need(keys(image, @[ @"width", @"height", @"bits" ], true) &&
             eq(image[@"width"], @96) && eq(image[@"height"], @96),
         @"contact photo dimensions");
    NSData *raw = unhex(image[@"bits"]);
    const uint8_t hdr[] = {0, 0, 0, 0, 0, 12, 0, 0, 0, 0, 0, 0, 0, 96, 0, 96};
    need(raw.length == 1168 && memcmp(raw.bytes, hdr, 16) == 0,
         @"contact photo bitmap");
    Obj bounds = F(@[
      @[ @"left", I(0) ], @[ @"top", I(0) ], @[ @"right", I(96) ],
      @[ @"bottom", I(96) ]
    ]);
    Obj picture = F(@[
      @[ @"viewStationery", S(@"pict") ], @[ @"viewClass", I(65612) ],
      @[ @"viewFlags", I(134217729) ], @[ @"viewJustify", I(6) ],
      @[ @"viewBounds", bounds ],
      @[
        @"icon", F(@[
          @[ @"bounds", bounds ],
          @[ @"bits", @{@"t" : @"binary", @"c" : S(@"bits"), @"v" : hex(raw)} ]
        ])
      ]
    ]);
    Obj paragraphs = slot(entry, @"notes");
    if (!paragraphs) {
      paragraphs = A(@[]);
      setSlot(entry, @"notes", paragraphs);
    }
    for (Obj para in paragraphs[@"v"]) {
      long long height =
          16 * (2 + notes.length / 26 +
                [[notes componentsSeparatedByString:@"\r"] count] - 1);
      setSlot(para, @"viewBounds", F(@[
                @[ @"left", I(0) ], @[ @"top", I(104) ], @[ @"right", I(240) ],
                @[ @"bottom", I(104 + height) ]
              ]));
    }
    [paragraphs[@"v"] insertObject:picture atIndex:0];
  }
  return {
      fields, entry, annual,
      bool(annual.count || addresses.count || all.count || truth(r[@"photo"]))};
}
struct Event {
  __strong NSMutableArray *fields;
  __strong NSMutableArray *entries;
  bool force;
};
static Event event(Obj r, NSString *where, Time current) {
  need(boolean(r[@"allDay"]) && boolean(r[@"reminderEnabled"]),
       @"event flags missing");
  need(!truth(r[@"seriesMaster"]) &&
           (!truth(r[@"series"]) ||
            (truth(r[@"originalStart"]) && isTrue(r[@"exceptionsComplete"]))),
       @"unexpanded/incomplete recurrence");
  NSString *title = nativeText(r[@"title"]);
  need(title.length, @"event title");
  bool all = [r[@"allDay"] boolValue];
  long long start, end;
  Time s = 0;
  std::vector<long long> days;
  if (all) {
    start = day(r[@"start"]);
    end = day(r[@"end"]);
    need(end > start && end - start <= 10080, @"all-day range");
    for (long long d = start; d < end; d += 1440)
      days.push_back(d);
  } else {
    s = instant(r[@"start"], r[@"sourceZone"]);
    Time e = instant(r[@"end"], get(r, @"endZone", r[@"sourceZone"]));
    auto a = project(s, where), b = project(e, where);
    start = a.first;
    end = b.first;
    need(a.second == b.second && end - start == (e - s) / 60 && end > start &&
             end - start <= 10080,
         @"duration/DST boundary");
    days.push_back(start);
  }
  long long alarm = -1;
  if ([r[@"reminderEnabled"] boolValue] && !truth(r[@"recurrence"])) {
    long long n = iv(r[@"reminderMinutes"]);
    need(n >= 0 && n <= 10080, @"reminder offset");
    need(truth(r[@"reminderBase"]) || !all, @"all-day reminder base required");
    Time base = truth(r[@"reminderBase"])
                    ? instant(r[@"reminderBase"], r[@"sourceZone"])
                    : s;
    Time fire = base - n * 60;
    need(fire > current, @"past enabled reminder");
    auto a = project(fire, where), b = project(base, where);
    alarm = a.first;
    need(a.second == b.second, @"reminder DST boundary");
  }
  NSString *notes = note(r), *location = nativeText(get(r, @"location", @""));
  if(location.length)notes=format(@"%@%@\u5730\u70b9\uff1a%@",notes,notes.length?@"\r\r":@"",location);
  auto fields = list(), entries = list();
  for (long long d : days) {
    auto f = list();
    field(f, @"kind", 0, @"", all ? @"event" : @"meeting");
    field(f, @"title", 0, @"", title);
    field(f, @"start", 0, @"", dateISO(epoch + d * 60, all));
    Obj ent = F(@[
      @[ @"class", S(@"meeting") ], @[ @"version", I(2) ],
      @[ @"viewStationery", S(all ? @"cribNote" : @"meeting") ],
      @[ @"mtgText", text(title) ], @[ @"mtgStartDate", I(d) ],
      @[ @"mtgDuration", I(all ? 0 : end - start) ]
    ]);
    if (!all)
      field(f, @"duration", 0, @"", @(end - start));
    if (alarm >= 0 && entries.count == 0) {
      setSlot(ent, @"mtgAlarm", I(alarm));
      field(f, @"alarm", 0, @"", @(start - alarm));
    }
    if (notes.length) {
      setSlot(ent, @"notesData", paragraph(notes));
      field(f, @"notes", 0, @"", notes);
    }
    [entries addObject:ent];
    [fields addObject:f];
  }
  if (truth(r[@"recurrence"])) {
    need(entries.count == 1, @"multi-day recurring event");
    Obj ent = entries[0];
    Series p = seriesProject(r, where);
    setSlot(ent, @"viewStationery", S(all ? @"cribNote" : @"repeatingMeeting"));
    setSlot(ent, @"repeatType", I(p.kind));
    setSlot(ent, @"mtgInfo", I(p.info));
    setSlot(ent, @"mtgStopDate", I(p.stop));
    setSlot(ent, @"exceptions", A(@[]));
    if ([r[@"reminderEnabled"] boolValue]) {
      long long n = iv(r[@"reminderMinutes"]);
      need(n >= 0 && n <= 10080, @"reminder offset");
      Time base =
          instant(get(r, @"reminderBase", r[@"start"]), r[@"sourceZone"]);
      long long offset = start - project(base, where).first + n;
      need(offset >= -10080 && offset <= 10080,
           @"repeat reminder base belongs to a different occurrence");
      setSlot(ent, @"mtgAlarm", I(offset));
    }
    std::map<long long, __strong Obj> exceptions;
    for (Obj value in array(get(r, @"deletedDates", @[])))
      exceptions[originalKey(r, value, where, p)] = B(false);
    for (Obj value in array(get(r, @"cancelledOccurrences", @[])))
      exceptions[cancelKey(r, value, where, p)] = B(false);
    for (Obj change in array(get(r, @"exceptions", @[]))) {
      need(boolean(change[@"record"][@"allDay"]) &&
               [change[@"record"][@"allDay"] boolValue] == all,
           @"modified occurrence changes all-day type; readable series retained");
      long long key = originalKey(r, change[@"originalStart"], where, p);
      Event changed = event(change[@"record"], where, current);
      need(changed.entries.count == 1, @"multi-day exception");
      Obj x = changed.entries[0];
      setSlot(x, @"viewStationery", S(all ? @"cribNote" : @"exceptionMeeting"));
      setSlot(x, @"originDate", I(key));
      exceptions[key] = x;
    }
    auto out = list();
    for (auto &v : exceptions)
      [out addObject:A(@[ I(v.first), v.second ])];
    setSlot(ent, @"exceptions", A(out));
  }
  return {
      fields, entries,
      bool(truth(r[@"recurrence"]) || (all && alarm >= 0) || location.length)};
}
struct Task {
  __strong NSMutableArray *fields;
  long long day;
  __strong Obj topic;
};
static Task task(Obj r) {
  need(boolean(r[@"reminderEnabled"]) && ![r[@"reminderEnabled"] boolValue],
       @"task clock reminder unsupported");
  NSDictionary *priorities = @{@"high" : @0, @"normal" : @1, @"low" : @3};
  need(contains(@[ @"notStarted", @"completed" ], r[@"status"]) &&
           priorities[r[@"importance"]],
       @"task status/priority");
  need(!truth(r[@"unexpandedRegeneration"]), @"unexpanded task recurrence");
  bool done = eq(r[@"status"], @"completed");
  if (has(r, @"isComplete"))
    need(boolean(r[@"isComplete"]) && [r[@"isComplete"] boolValue] == done,
         @"inconsistent completion");
  if (has(r, @"percentComplete"))
    need(integer(r[@"percentComplete"]) &&
             iv(r[@"percentComplete"]) == (done ? 100 : 0),
         @"partial progress unsupported");
  long long d = day(r[@"due"]);
  NSString *title = nativeText(r[@"title"]);
  need(title.length, @"task title");
  NSString *notes = note(r, nil, true);
  NSString *rendered = nativeText(
      format(@"%@%@", title, notes.length ? format(@"\r\r%@", notes) : @""));
  int priority = [priorities[r[@"importance"]] intValue];
  auto f = list();
  field(f, @"title", 0, @"", rendered);
  field(f, @"date", 0, @"", dateISO(epoch + d * 60, true));
  field(f, @"priority", 0, @"", @(priority + 1));
  field(f, @"completed", 0, @"", @(int(done)));
  Obj topic = F(@[
    @[ @"text", text(rendered) ], @[ @"unique", I(0) ],
    @[ @"mtgPriority", I(priority) ], @[ @"mtgDone", B(done) ],
    @[ @"styles", A(@[ I(rendered.length), I(12291) ]) ]
  ]);
  return {f, d, topic};
}
static Obj csvFile(NSString *app, NSArray *records, size_t cap) {
  if (records.count > 100)
    return nil;
  auto rows = [NSMutableArray arrayWithObject:@[
    @"schema", @"record", @"field", @"index", @"label", @"value"
  ]];
  for (NSUInteger i = 0; i < records.count; i++)
    for (NSArray *f in records[i])
      [rows addObject:@[
        format(@"ubx.%@/1", app), format(@"%lu", (unsigned long)i), f[0], f[1],
        f[2], f[3]
      ]];
  if (rows.count > 2001)
    return nil;
  NSData *raw;
  try {
    raw = gbEncode(csvWrite(rows));
  } catch (const Error &) {
    return nil;
  }
  if (raw.length > cap)
    return nil;
  return F(@[
    @[ @"action", S(@"import") ], @[ @"kind", S(app) ],
    @[ @"bytes", @{@"t" : @"binary", @"c" : S(@"binary"), @"v" : hex(raw)} ]
  ]);
}
struct Materialized {
  __strong Obj file;
  size_t count;
};
static Materialized materialize(NSString *app, NSArray *items, NSString *where,
                                NSString *mode, Time current, bool all, bool forceNative = false) {
  auto csv = list(), native = list(), roots = list();
  bool force = forceNative;
  std::vector<long long> todoDays;
  NSMutableArray *todoTopics = list();
  for (Obj r in items) {
    if (eq(app, @"names")) {
      auto c = contact(r, mode);
      [csv addObject:c.fields];
      size_t key = native.count;
      [roots addObject:I(key)];
      [native addObject:item(app, @"Names", c.entry, key)];
      force |= c.force;
      for (NSArray *v in c.annual) {
        size_t child = native.count;
        long long date = [v[1] longLongValue];
        Civil d = civil(epoch + date * 60);
        NSString *full = format(@"%@%@", sget(get(r, @"name", @{}), @"last"),
                                sget(get(r, @"name", @{}), @"first"));
        Obj annual = F(@[
          @[ @"class", S(@"meeting") ], @[ @"version", I(2) ],
          @[ @"viewStationery", S(@"cribNote") ],
          @[
            @"mtgText",
            text(format(@"%@%@", eq(v[0], @"bday") ? @"生日：" : @"纪念日：",
                        full))
          ],
          @[ @"mtgStartDate", I(date) ], @[ @"mtgDuration", I(0) ],
          @[ @"repeatType", I(3) ], @[ @"mtgInfo", I(d.month * 256 + d.day) ],
          @[ @"mtgStopDate", I(97829280) ], @[ @"exceptions", A(@[]) ],
          @[ @"mtgIconType", S(@"annualEvent") ]
        ]);
        setSlot(c.entry, eq(v[0], @"bday") ? @"bdayEvent" : @"anniversaryEvent",
                link(child));
        [native addObject:item(@"dates", @"Repeat Notes", annual, child)];
      }
    } else if (eq(app, @"dates")) {
      auto e = event(r, where, current);
      [csv addObjectsFromArray:e.fields];
      force |= e.force;
      std::function<void(Obj)> places = [&](Obj n) {
        if (eq(n[@"t"], @"frame")) {
          if (eq(slot(n, @"class"), S(@"nameRef.meetingPlace")) &&
              !slot(n, @"_alias")) {
            size_t key = native.count;
            setSlot(n, @"_alias", link(key));
            Obj company = slot(n, @"company");
            Obj card = F(@[
              @[ @"class", S(@"company") ],
              @[ @"name", F(@[ @[ @"class", S(@"person") ] ]) ],
              @[ @"company", company ],
              @[ @"sorton", text(company[@"v"], @"name") ],
              @[ @"cardType", I(1) ], @[ @"version", I(2) ]
            ]);
            [native addObject:item(@"names", @"Names", card, key)];
          }
          for (NSArray *p in n[@"v"])
            places(p[1]);
        } else if (eq(n[@"t"], @"array"))
          for (Obj x in n[@"v"])
            places(x);
      };
      for (Obj entry in e.entries) {
        size_t key = native.count;
        [roots addObject:I(key)];
        bool isAll = [r[@"allDay"] boolValue];
        NSString *soup = truth(r[@"recurrence"])
                             ? (isAll ? @"Repeat Notes" : @"Repeat Meetings")
                             : (isAll ? @"Calendar Notes" : @"Calendar");
        [native addObject:item(app, soup, entry, key)];
        places(entry);
      }
    } else {
      auto t = task(r);
      [csv addObject:t.fields];
      auto it = std::find(todoDays.begin(), todoDays.end(), t.day);
      size_t key = it - todoDays.begin();
      if (it == todoDays.end()) {
        todoDays.push_back(t.day);
        [todoTopics addObject:list()];
      }
      [todoTopics[key] addObject:t.topic];
    }
  }
  if (eq(app, @"todos")) {
    for (size_t i = 0; i < todoDays.size(); i++) {
      NSArray *topics = todoTopics[i];
      need(topics.count <= 1024, @"native day topic limit");
      for (NSUInteger j = 0; j < topics.count; j++)
        setSlot(topics[j], @"unique", I(j));
      [roots addObject:I(i)];
      [native
          addObject:item(app, @"To Do List", F(@[
                           @[ @"class", S(@"todo") ],
                           @[ @"date", I(todoDays[i]) ],
                           @[ @"topics", A(topics) ],
                           @[ @"needsSort", B(true) ], @[ @"lastWidth", I(0) ]
                         ]),
                         i)];
    }
  }
  need(native.count <= 100, @"materialized native record limit");
  size_t content = 0;
  for (Obj r in native)
    walk(r, [&](Obj n) {
      if (eq(n[@"t"], @"string"))
        content += utf16(n[@"v"], true).length;
      else if (eq(n[@"t"], @"binary"))
        content += unhex(n[@"v"]).length;
    });
  need(content <= 196608, @"native child content byte limit");
  Obj file = force ? nil : csvFile(app, csv, all ? 16384 : 65536);
  if (!file)
    file = F(@[
      @[ @"action", S(@"archiveImport") ], @[ @"kind", S(app) ],
      @[ @"bundle", bundle(native, roots) ]
    ]);
  encode(file);
  return {file, native.count};
}
Obj projectNativeRecord(Obj record, NSString *app, Obj profile) {
  Obj r=validateRecord(record);
  return materialize(app,@[r],profile[@"zone"],profile[@"birthdayMode"],now(),true,true).file;
}
static NSArray *dayGroups(NSArray *items) {
  auto groups = list();
  std::vector<long long> days;
  for (Obj r in items) {
    long long d = day(r[@"due"]);
    auto it = std::find(days.begin(), days.end(), d);
    size_t i = it - days.begin();
    if (it == days.end()) {
      days.push_back(d);
      [groups addObject:list()];
    }
    [groups[i] addObject:r];
  }
  return groups;
}
static NSArray *flatten(NSArray *groups, NSUInteger begin, NSUInteger count) {
  auto a = list();
  for (NSUInteger i = begin; i < begin + count; i++)
    [a addObjectsFromArray:groups[i]];
  return a;
}
NSData *buildSnapshot(Obj input, Obj *manifest) {
  need(obj(input) && eq(input[@"schema"], @"ubx.online-snapshot/1") &&
           isTrue(input[@"complete"]),
       @"complete canonical snapshot required");
  need(keys(input, words(@"schema complete applications zone zoneConfirmed "
                         @"birthdayMode calendarRange calendarScope sources")),
       @"unknown snapshot fields");
  NSArray *apps = input[@"applications"];
  need(arr(apps) && apps.count &&
           [NSSet setWithArray:apps].count == apps.count &&
           [[NSSet setWithArray:apps] isSubsetOfSet:[NSSet setWithArray:@[
                                        @"names", @"dates", @"todos"
                                      ]]],
       @"selected applications");
  NSString *where = input[@"zone"];
  zone(where);
  need(isTrue(input[@"zoneConfirmed"]), @"Newton zone confirmation required");
  NSString *mode = input[@"birthdayMode"];
  need(contains(@[ @"contacts", @"calendar" ], mode),
       @"birthday delivery mode required");
  bool all = eq(input[@"calendarScope"], @"all");
  if (contains(apps, @"dates") && !all) {
    Obj r = get(input, @"calendarRange", @{});
    need(keys(r, @[ @"start", @"end" ], true) &&
             day(r[@"end"]) > day(r[@"start"]),
         @"explicit calendar range required");
  }
  NSArray *sources = input[@"sources"];
  need(arr(sources) && sources.count, @"selected sources required");
  auto records = dict();
  auto reports = list();
  for (NSString *app in apps)
    records[app] = list();
  auto seen = [NSMutableSet set];
  NSDictionary *types =
      @{@"names" : @"contact", @"dates" : @"event", @"todos" : @"task"};
  for (Obj s in sources) {
    need(obj(s) && contains(@[ @"graph", @"ews" ], s[@"provider"]) &&
             str(s[@"account"]) && [s[@"account"] length],
         @"provider/account");
    need(
        keys(s,
             words(
                 @"provider account complete nextPage records skipped fields identity")),
        @"unknown source fields");
    need(isTrue(s[@"complete"]) && has(s, @"nextPage") &&
             s[@"nextPage"] == null(),
         @"source pagination incomplete/failed");
    need(obj(s[@"records"]) && eq([NSSet setWithArray:[s[@"records"] allKeys]],
                                  [NSSet setWithArray:apps]),
         @"every selected application must have a complete list, including "
         @"empty lists");
    if (truth(s[@"skipped"]) || truth(s[@"fields"]))
      [reports addObject:@{
        @"provider" : s[@"provider"],
        @"account" : s[@"account"],
        @"skipped" : get(s, @"skipped", @[]),
        @"fields" : get(s, @"fields", @[])
      }];
    for (NSString *app in apps) {
      for (Obj original in array(s[@"records"][app])) {
        Obj r = validateRecord(original);
        need(eq(r[@"kind"], types[app]), @"source resource mismatch");
        if (original[@"id"]) {
          NSArray *k = @[ s[@"provider"], s[@"account"], app, original[@"id"] ];
          need(![seen containsObject:k],
               @"duplicate source ID within snapshot");
          [seen addObject:k];
        }
        if (eq(r[@"kind"], @"event") && isTrue(r[@"cancelled"]))
          continue;
        [records[app] addObject:r];
      }
    }
  }
  auto files = list();
  auto counts = dict();
  size_t total = 0;
  Time current = now();
  for (NSString *app in apps) {
    NSArray *items = records[app];
    counts[app] = @(items.count);
    auto chunks = list();
    if (!all) {
      need(items.count <= (eq(app, @"todos") ? 102400 : 100), @"record limit");
      [chunks addObject:items];
    } else if (eq(app, @"todos")) {
      NSArray *g = dayGroups(items);
      for (NSUInteger i = 0; i < g.count; i += 64)
        [chunks addObject:flatten(g, i, std::min(NSUInteger(64), g.count - i))];
      if (!chunks.count)
        [chunks addObject:@[]];
    } else {
      NSUInteger size = eq(app, @"names") ? 32 : 7;
      for (NSUInteger i = 0; i < items.count; i += size)
        [chunks addObject:[items subarrayWithRange:NSMakeRange(
                                                       i, std::min(size,
                                                                   items.count -
                                                                       i))]];
      if (!chunks.count)
        [chunks addObject:@[]];
    }
    while (chunks.count) {
      NSArray *chunk = chunks[0];
      [chunks removeObjectAtIndex:0];
      try {
        auto m = materialize(app, chunk, where, mode, current, all);
        [files addObject:m.file];
        total += m.count;
      } catch (const Error &) {
        if (!all || chunk.count < 2)
          throw;
        NSArray *left, *right;
        if (eq(app, @"todos")) {
          NSArray *g = dayGroups(chunk);
          if (g.count < 2)
            throw;
          NSUInteger middle = g.count / 2;
          left = flatten(g, 0, middle);
          right = flatten(g, middle, g.count - middle);
        } else {
          NSUInteger middle = chunk.count / 2;
          left = [chunk subarrayWithRange:NSMakeRange(0, middle)];
          right = [chunk
              subarrayWithRange:NSMakeRange(middle, chunk.count - middle)];
        }
        [chunks insertObject:right atIndex:0];
        [chunks insertObject:left atIndex:0];
      }
    }
    if (!all)
      need(total <= 100, @"snapshot combined native record limit");
  }
  need(files.count <= 256, @"snapshot child file limit");
  auto appSymbols = list();
  for (NSString *app in apps)
    [appSymbols addObject:S(app)];
  Obj envelope = F(@[
    @[ @"format", S(@"ubx.snapshot/1") ], @[ @"applications", A(appSymbols) ],
    @[ @"zone", T(where) ], @[ @"files", A(files) ]
  ]);
  NSData *raw = encode(envelope);
  Obj report = reports.count ? @{
    @"schema" : @"ubx.online-report/2",
    @"accepted" : counts,
    @"sources" : reports
  }
                             : nil;
  NSData *packed = pack(raw, report);
  need(raw.length <= 1048576 && packed.length <= 4194304,
       @"snapshot transport limit");
  if (manifest) {
    size_t skipped = 0, fields = 0;
    for (Obj r in reports) {
      skipped += [r[@"skipped"] count];
      fields += [r[@"fields"] count];
    }
    *manifest = @{
      @"schema" : @"ubx.snapshot-manifest/1",
      @"applications" : apps,
      @"sourceCounts" : counts,
      @"nativeRecords" : @(total),
      @"zone" : where,
      @"complete" : @YES,
      @"calendarScope" : get(input, @"calendarScope", @"range"),
      @"skippedCount" : @(skipped),
      @"fieldChangeCount" : @(fields),
      @"sha256" : sha256(packed)
    };
  }
  return packed;
}
} // namespace ubx
