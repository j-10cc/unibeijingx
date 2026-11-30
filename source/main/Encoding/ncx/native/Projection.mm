// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Source.h"
namespace ubx {
#include "HTMLReferences.inc"
void skip(NSMutableArray *rows, NSString *app, Obj identifier, const Error &e) {
  require(contains(
              @[
                @"invalid-source", @"unsupported-field", @"incomplete-detail",
                @"missing-record", @"validation"
              ],
              e.code),
          [NSString stringWithUTF8String:e.what()], e.code);
  if (str(identifier))
    for (Obj row in rows)
      if (eq(row[@"application"], app) && eq(row[@"id"], identifier))
        return;
  require(rows.count < itemLimit, @"Skipped-record report limit", @"limit");
  NSString *reason = [NSString stringWithUTF8String:e.what()];
  [rows addObject:@{
    @"application" : app,
    @"id" : str(identifier) ? identifier : null(),
    @"code" : eq(e.code, @"validation") ? @"native-representation" : e.code,
    @"reason" : prefix(reason, 512)
  }];
}
void Fields::changed(NSString *field, NSString *reason, NSString *action) {
  Obj row = @{
    @"application" : app,
    @"id" : identifier,
    @"field" : prefix(field, 256),
    @"action" : action,
    @"reason" : prefix(reason, 512)
  };
  if (![report containsObject:row])
    [report addObject:row];
}
void Fields::failed(NSString *field, const Error &e) {
  auto rows = list();
  skip(rows, app, identifier, e);
  changed(field, rows[0][@"reason"]);
}
NSString *Fields::clean(Obj value, NSString *field) {
  need(str(value), @"Expected text");
  NSString *s = value;
  auto out = [NSMutableString string];
  bool altered = false;
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if (!c || c == 63232 || c == 63233 || (c >= 0xd800 && c <= 0xdfff)) {
      if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length &&
          [s characterAtIndex:i + 1] >= 0xdc00 &&
          [s characterAtIndex:i + 1] <= 0xdfff)
        i++;
      [out appendString:@"□"];
      altered = true;
    } else
      [out appendString:[[NSString alloc] initWithCharacters:&c length:1]];
  }
  if (altered)
    changed(field, @"Unsupported Unicode replaced with □", @"converted");
  if (out.length > 4096) {
    changed(field, @"Text shortened to the native field limit", @"converted");
    return [out substringToIndex:4096];
  }
  return out;
}
static NSString *entityText(NSString *s) {
  auto out = [NSMutableString string];
  for (NSUInteger i = 0; i < s.length; i++) {
    unichar c = [s characterAtIndex:i];
    if (c != '&') {
      [out appendString:[[NSString alloc] initWithCharacters:&c length:1]];
      continue;
    }
    NSUInteger start = i + 1;
    if (start < s.length && [s characterAtIndex:start] == '#') {
      NSUInteger j = start + 1;
      bool hex = j < s.length && ([s characterAtIndex:j] == 'x' ||
                                  [s characterAtIndex:j] == 'X');
      if (hex)
        j++;
      NSUInteger digits = j;
      uint64_t value = 0;
      while (j < s.length) {
        unichar x = [s characterAtIndex:j];
        int digit = x >= '0' && x <= '9'          ? x - '0'
                    : hex && x >= 'a' && x <= 'f' ? x - 'a' + 10
                    : hex && x >= 'A' && x <= 'F' ? x - 'A' + 10
                                                  : -1;
        if (digit < 0)
          break;
        value = std::min(uint64_t(0x200000), value * (hex ? 16 : 10) + digit);
        j++;
      }
      if (j > digits) {
        if (j < s.length && [s characterAtIndex:j] == ';')
          j++;
        i = j - 1;
        static const uint32_t win[] = {
            0x20ac, 0x81,   0x201a, 0x192,  0x201e, 0x2026, 0x2020, 0x2021,
            0x2c6,  0x2030, 0x160,  0x2039, 0x152,  0x8d,   0x17d,  0x8f,
            0x90,   0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
            0x2dc,  0x2122, 0x161,  0x203a, 0x153,  0x9d,   0x17e,  0x178};
        if (value >= 0x80 && value <= 0x9f)
          value = win[value - 0x80];
        if (!value || value > 0x10ffff || (value >= 0xd800 && value <= 0xdfff))
          value = 0xfffd;
        if ((value >= 1 && value <= 8) || value == 11 ||
            (value >= 14 && value <= 31) || (value >= 0x7f && value <= 0x9f) ||
            value == 0xfffe || value == 0xffff ||
            (value >= 0xfdd0 && value <= 0xfdef) ||
            (value & 0xffff) == 0xfffe || (value & 0xffff) == 0xffff)
          continue;
        if (value <= 0xffff) {
          unichar u = value;
          [out appendString:[[NSString alloc] initWithCharacters:&u length:1]];
        } else {
          unichar u[] = {unichar(0xd800 + ((value - 0x10000) >> 10)),
                         unichar(0xdc00 + ((value - 0x10000) & 1023))};
          [out appendString:[[NSString alloc] initWithCharacters:u length:2]];
        }
        continue;
      }
    }
    bool found = false;
    for (NSUInteger n = std::min(NSUInteger(33), s.length - start); n > 0;
         n--) {
      NSString *k = [s substringWithRange:NSMakeRange(start, n)];
      NSString *value = htmlReferences()[k];
      if (value) {
        [out appendString:fromUTF16(unhex(value))];
        i = start + n - 1;
        found = true;
        break;
      }
    }
    if (!found)
      [out appendString:@"&"];
  }
  return out;
}
static NSString *plainHTML(NSString *s) {
  auto out = [NSMutableString string];
  auto hidden = list();
  NSUInteger i = 0;
  while (i < s.length) {
    NSRange range = [s rangeOfString:@"<"
                             options:0
                               range:NSMakeRange(i, s.length - i)];
    NSUInteger end = range.location == NSNotFound ? s.length : range.location;
    if (!hidden.count)
      [out appendString:entityText(
                            [s substringWithRange:NSMakeRange(i, end - i)])];
    if (end == s.length)
      break;
    i = end;
    if (i + 4 <= s.length &&
        eq([s substringWithRange:NSMakeRange(i, 4)], @"<!--")) {
      NSRange close = [s rangeOfString:@"-->"
                               options:0
                                 range:NSMakeRange(i + 4, s.length - i - 4)];
      i = close.location == NSNotFound ? s.length : close.location + 3;
      continue;
    }
    NSUInteger j = i + 1;
    unichar quote = 0;
    for (; j < s.length; j++) {
      unichar c = [s characterAtIndex:j];
      if (quote) {
        if (c == quote)
          quote = 0;
      } else if (c == '\'' || c == '"')
        quote = c;
      else if (c == '>')
        break;
    }
    if (j == s.length) {
      if (!hidden.count)
        [out appendString:entityText([s substringFromIndex:i])];
      break;
    }
    NSString *tag = [[s substringWithRange:NSMakeRange(i + 1, j - i - 1)]
        stringByTrimmingCharactersInSet:NSCharacterSet
                                            .whitespaceAndNewlineCharacterSet];
    bool closing = [tag hasPrefix:@"/"];
    if (closing)
      tag = [tag substringFromIndex:1];
    NSRange stop =
        [tag rangeOfCharacterFromSet:[[NSCharacterSet
                                         characterSetWithCharactersInString:
                                             @"abcdefghijklmnopqrstuvwxyzABCDEF"
                                             @"GHIJKLMNOPQRSTUVWXYZ0123456789"]
                                         invertedSet]];
    if (stop.location != NSNotFound)
      tag = [tag substringToIndex:stop.location];
    tag = tag.lowercaseString;
    if (!closing) {
      if (contains(@[ @"script", @"style", @"head" ], tag))
        [hidden addObject:tag];
      if (!hidden.count &&
          contains(@[ @"br", @"p", @"div", @"li", @"tr", @"h1", @"h2", @"h3" ],
                   tag))
        [out appendString:@"\n"];
    } else {
      if (hidden.count && eq(hidden.lastObject, tag))
        [hidden removeLastObject];
      else if (!hidden.count && contains(@[ @"p", @"div", @"li", @"tr" ], tag))
        [out appendString:@"\n"];
    }
    i = j + 1;
  }
  NSRegularExpression *r =
      [NSRegularExpression regularExpressionWithPattern:@"\n[ \t]*\n+"
                                                options:0
                                                  error:NULL];
  return [[r stringByReplacingMatchesInString:out
                                      options:0
                                        range:NSMakeRange(0, out.length)
                                 withTemplate:@"\n\n"]
      stringByTrimmingCharactersInSet:NSCharacterSet
                                          .whitespaceAndNewlineCharacterSet];
}
NSString *Fields::body(Obj value, Obj kind, NSString *field) {
  Obj v = truth(value) ? value : @"";
  need(str(v), @"Expected body text");
  NSString *s = v;
  if (eq([[kind description] lowercaseString], @"html")) {
    s = plainHTML(s);
    changed(field, @"HTML converted to readable text; visual styling omitted",
            @"converted");
  }
  return clean(s, field);
}
Obj normalTime(Obj value, Obj selection, Fields &f, NSString *field) {
  try {
    need(obj(value), @"Invalid time");
    NSString *s = string(value[@"dateTime"]),
             *where = string(value[@"timeZone"]);
    auto p = parseISO(s, false);
    Civil c = civil(p.wall);
    NSRegularExpression *re =
        [NSRegularExpression regularExpressionWithPattern:@"\\.[0-9]*[1-9]"
                                                  options:0
                                                    error:NULL];
    if (c.second || [re numberOfMatchesInString:s
                                        options:0
                                          range:NSMakeRange(0, s.length)])
      f.changed(field, @"Seconds rounded down to native minute precision",
                @"converted");
    NSString *text = dateISO(p.wall - c.second, false, true);
    if (p.offset) {
      int off = p.secondsEast;
      text = [text
          stringByAppendingString:format(@"%c%02d:%02d", off < 0 ? '-' : '+',
                                         abs(off) / 3600,
                                         (abs(off) % 3600) / 60)];
    }
    instant(text, where);
    return @{@"dateTime" : text, @"timeZone" : where};
  } catch (const Error &) {
    f.originals[field] = value ?: null();
    f.changed(
        field,
        @"Invalid time; record shown on import day with source time in detail",
        @"fallback");
    NSString *d = today(selection[@"zone"]);
    return @{
      @"dateTime" : [d stringByAppendingString:eq(field.lowercaseString, @"end")
                                                   ? @"T10:00:00"
                                                   : @"T09:00:00"],
      @"timeZone" : selection[@"zone"]
    };
  }
}
static Obj ensure(Obj record, NSString *k) {
  if (!obj(record[k]))
    record[k] = dict();
  return record[k];
}
void markIncompleteSeries(Obj record, NSString *path, Obj identifier, Obj originalStart) {
  Obj fields = ensure(ensure(record, @"details"), @"sourceFields");
  if (!arr(fields[@"unresolvedOccurrences"]))
    fields[@"unresolvedOccurrences"] = list();
  [fields[@"unresolvedOccurrences"] addObject:@{
    @"field" : path, @"id" : identifier ?: null(),
    @"originalStart" : originalStart ?: null()
  }];
}
Obj finishProjection(Obj r, Obj selection, Fields &f) {
  if (f.originals.count)
    [ensure(ensure(r, @"details"), @"sourceFields")
        addEntriesFromDictionary:f.originals];
  if (eq(r[@"kind"], @"contact")) {
    Obj n = get(r, @"name", @{});
    if (!truth(n[@"first"]) && !truth(n[@"last"]) && !truth(r[@"company"])) {
      Obj display = get(get(r, @"details", @{}), @"displayName");
      r[@"name"] = [@{
        @"last" : str(display) && truth(display) ? display : @"未命名联系人"
      } mutableCopy];
      f.changed(@"name", @"Display name or placeholder used for missing name",
                @"fallback");
    }
  } else if (eq(r[@"kind"], @"task")) {
    if (!truth(r[@"title"])) {
      r[@"title"] = @"未命名待办";
      f.changed(@"title", @"Placeholder used for empty title", @"fallback");
    }
    if (!contains(@[ @"completed", @"notStarted" ], r[@"status"])) {
      ensure(ensure(r, @"details"), @"sourceFields")[@"status"] = r[@"status"];
      r[@"status"] = @"notStarted";
      f.changed(@"status", @"Intermediate progress retained as readable detail",
                @"converted");
    }
    Obj due = r[@"due"];
    try {
      if (obj(due)) {
        NSString *d = string(due[@"dateTime"]);
        need(d.length >= 10, @"invalid due date");
        due = [d substringToIndex:10];
      } else if (str(due)) {
        need([due length] >= 10, @"invalid due date");
        due = [due substringToIndex:10];
      }
      day(due);
    } catch (const Error &) {
      due = today(selection[@"zone"]);
      ensure(ensure(r, @"details"), @"sourceFields")[@"dueDate"] =
          @"未设到期日；Newton 承载日为本次导入日";
      f.changed(@"due",
                @"No usable due date; placed on import day, explicitly "
                @"labelled as not a source due date",
                @"fallback");
    }
    r[@"due"] = due;
    if (truth(r[@"reminderEnabled"])) {
      ensure(ensure(r, @"details"), @"sourceFields")[@"reminder"] =
          get(r, @"reminderInstant", null());
      r[@"reminderEnabled"] = @NO;
      [r removeObjectForKey:@"reminderInstant"];
      f.changed(@"reminder",
                @"Clock reminder retained as detail without native scheduling",
                @"converted");
    }
    if (!contains(@[ @"high", @"normal", @"low" ], r[@"importance"])) {
      r[@"importance"] = @"normal";
      f.changed(@"importance", @"Unknown priority replaced with normal",
                @"fallback");
    }
    [r removeObjectForKey:@"unexpandedRegeneration"];
  } else {
    if (!truth(r[@"title"])) {
      r[@"title"] = @"未命名日程";
      f.changed(@"title", @"Placeholder used for empty title", @"fallback");
    }
    if (truth(r[@"reminderEnabled"])) {
      try {
        Time base = instant(truth(r[@"reminderBase"]) ? r[@"reminderBase"]
                                                      : r[@"start"],
                            r[@"sourceZone"]);
        long long offset = iv(r[@"reminderMinutes"]);
        if (base - offset * 60 <= now() && !truth(r[@"recurrence"])) {
          ensure(ensure(r, @"details"),
                 @"sourceFields")[@"pastReminderMinutes"] =
              r[@"reminderMinutes"];
          r[@"reminderEnabled"] = @NO;
          f.changed(
              @"reminder",
              @"Expired reminder not scheduled; historical event retained",
              @"converted");
        }
      } catch (const Error &) {
        r[@"reminderEnabled"] = @NO;
        f.changed(@"reminder", @"Invalid reminder omitted; event retained");
      }
    }
  }
  return r;
}
Obj graphProjection(Obj record, NSString *app, NSMutableArray *changes,
                    Obj selection) {
  Fields f(app, record[@"id"], changes);
  Obj body = get(record, @"body");
  if (!truth(body))
    body = @{@"contentType" : @"text", @"content" : @""};
  auto seed = dict();
  NSArray *allowed;
  std::function<Obj(Obj)> mapper;
  if (eq(app, @"names")) {
    for (NSString *k in graphNullable(app))
      seed[k] = null();
    [seed addEntriesFromDictionary:@{
      @"id" : record[@"id"],
      @"givenName" : @"",
      @"surname" : @"",
      @"businessPhones" : list(),
      @"homePhones" : list(),
      @"emailAddresses" : list(),
      @"personalNotes" : @""
    }];
    mapper = graphContact;
    allowed = [graphContactFields()
        arrayByAddingObjectsFromArray:graphContactDetails().allKeys];
  } else if (eq(app, @"dates")) {
    [seed addEntriesFromDictionary:@{
      @"id" : record[@"id"],
      @"subject" : @"",
      @"start" : get(record, @"start", null()),
      @"end" : get(record, @"end", null()),
      @"isAllDay" : @NO,
      @"isReminderOn" : @NO,
      @"type" : @"singleInstance",
      @"isCancelled" : @NO,
      @"hasAttachments" : @NO,
      @"body" : @{@"contentType" : @"text", @"content" : @""}
    }];
    seed[@"start"] = normalTime(seed[@"start"], selection, f, @"start");
    seed[@"end"] = normalTime(seed[@"end"], selection, f, @"end");
    for (NSString *k in @[ @"originalStartTimeZone", @"originalEndTimeZone" ])
      if (truth(record[k]))
        seed[k] = record[k];
    mapper = graphEvent;
    auto a = [graphEventFields() mutableCopy];
    [a removeObjectsInArray:
            words(@"start end type seriesMasterId originalStart recurrence "
                  @"cancelledOccurrences isCancelled")];
    allowed = a;
  } else {
    [seed addEntriesFromDictionary:@{
      @"id" : record[@"id"],
      @"title" : @"",
      @"dueDateTime" : null(),
      @"status" : @"notStarted",
      @"importance" : @"normal",
      @"isReminderOn" : @NO,
      @"hasAttachments" : @NO,
      @"body" : @{@"contentType" : @"text", @"content" : @""}
    }];
    mapper = graphTask;
    auto a = [graphTaskFields() mutableCopy];
    [a removeObject:@"reminderDateTime"];
    allowed = a;
  }
  if (!eq(app, @"names")) {
    try {
      need(obj(body), @"Invalid body");
      body = @{
        @"contentType" : @"text",
        @"content" : f.body(get(body, @"content", @""),
                            get(body, @"contentType", @"text"))
      };
    } catch (const Error &) {
      body = @{@"contentType" : @"text", @"content" : @""};
      f.changed(@"body", @"Invalid body omitted; other fields retained");
    }
  }
  for (NSString *k in record) {
    Obj value = record[k];
    if (contains(
            @[
              @"isReminderOn", @"reminderMinutesBeforeStart",
              @"reminderDateTime"
            ],
            k))
      continue;
    if (contains(graphUnsupported(), k)) {
      if (contains(@[ @"checklistItems", @"linkedResources" ], k) &&
          arr(value) && [value count]) {
        auto lines = list();
        for (Obj v in value)
          if (obj(v)) {
            if (eq(k, @"checklistItems"))
              [lines
                  addObject:format(@"%@%@",
                                   truth(v[@"isChecked"]) ? @"[x] " : @"[ ] ",
                                   [get(v, @"displayName", @"") description])];
            else
              [lines addObject:format(@"%@ %@",
                                      [get(v, @"displayName", @"") description],
                                      [get(v, @"webUrl", @"") description])];
          }
        auto b = (NSMutableDictionary *)copy(seed[@"body"]);
        NSString *old = sget(b, @"content");
        b[@"content"] = format(@"%@%@%@", old, old.length ? @"\n" : @"",
                               [lines componentsJoinedByString:@"\n"]);
        seed[@"body"] = b;
        f.changed(k,
                  @"Converted to readable task detail without native "
                  @"checkbox/link controls",
                  @"converted");
        continue;
      }
      if (meaningful(value))
        f.changed(k, @"No native field mapping; other fields retained");
      continue;
    }
    if (!contains(allowed, k)) {
      if (!contains(graphMeta(), k) && !metadata(k) &&
          ![k hasSuffix:@"@odata.context"] &&
          !contains(words(@"type seriesMasterId originalStart recurrence "
                          @"cancelledOccurrences isCancelled start end"),
                    k) &&
          meaningful(value))
        f.changed(k, @"No native field mapping; other fields retained");
      continue;
    }
    if (contains(words(@"givenName surname title companyName jobTitle birthday "
                       @"businessHomePage personalNotes subject"),
                 k) &&
        !none(value) && !str(value)) {
      f.changed(k, @"Invalid text field omitted; other fields retained");
      f.originals[k] = value;
      continue;
    }
    if (eq(k, @"isAllDay") && !boolean(value)) {
      f.changed(k, @"Invalid all-day flag omitted; time fields retained");
      continue;
    }
    if (eq(k, @"body"))
      value = body;
    else if (eq(k, @"personalNotes"))
      value = f.clean(truth(value) ? value : @"", k);
    else if (str(value))
      value = f.clean(value, k);
    if (contains(@[ @"homeAddress", @"businessAddress", @"otherAddress" ], k) &&
        obj(value)) {
      auto d = dict();
      for (NSString *c in value) {
        Obj v = value[c];
        if (!contains(words(@"street city state postalCode countryOrRegion"),
                      c) ||
            (!none(v) && !str(v)))
          f.changed(
              format(@"%@.%@", k, c),
              @"Invalid address component omitted; other components retained");
        else
          d[c] = v;
      }
      value = d;
    }
    bool members =
        arr(value) &&
        contains(@[ @"businessPhones", @"homePhones", @"emailAddresses" ], k);
    if (members)
      seed[k] = list();
    NSArray *candidates = members ? value : @[ value ];
    for (NSUInteger i = 0; i < candidates.count; i++) {
      Obj v = candidates[i];
      NSString *path = members ? format(@"%@[%lu]", k, (unsigned long)i) : k;
      if (eq(k, @"emailAddresses") && obj(v) && !none(v[@"name"]) &&
          !str(v[@"name"])) {
        v = copy(v);
        v[@"name"] = @"";
        f.changed([path stringByAppendingString:@".name"],
                  @"Invalid email label omitted; address retained");
      }
      auto trial = (NSMutableDictionary *)copy(seed);
      if (members)
        [trial[k] addObject:v];
      else
        trial[k] = v;
      try {
        if (members) {
          if (eq(k, @"emailAddresses"))
            need(obj(v) && str(v[@"address"]) && truth(v[@"address"]),
                 @"Invalid email");
          else
            need(str(v) && truth(v), @"Invalid phone");
        }
        mapper(trial);
      } catch (const Error &) {
        f.changed(path, @"Field cannot be mapped; other fields retained");
        continue;
      }
      seed = trial;
    }
  }
  auto trial = (NSMutableDictionary *)copy(seed);
  for (NSString *k in
       @[ @"isReminderOn", @"reminderMinutesBeforeStart", @"reminderDateTime" ])
    if (has(record, k)) {
      if (eq(k, @"isReminderOn") && !boolean(record[k]))
        f.changed(k, @"Invalid reminder flag omitted");
      else
        trial[k] = record[k];
    }
  Obj result;
  try {
    result = mapper(trial);
  } catch (const Error &) {
    f.changed(@"reminder", @"Invalid reminder fields; other fields retained");
    result = mapper(seed);
  }
  if (isTrue(record[@"isCancelled"]) && eq(app, @"dates")) {
    result[@"title"] = format(@"[已取消] %@", result[@"title"]);
    result[@"reminderEnabled"] = @NO;
  }
  if (eq(app, @"dates") && eq(record[@"type"], @"seriesMaster")) {
    result[@"recurrence"] = copy(get(record, @"recurrence", null()));
    if (!obj(result[@"recurrence"])) {
      f.changed(@"recurrence", @"Series rule is unavailable; main entry retained without native recurrence", @"fallback");
      markIncompleteSeries(result, @"recurrence", record[@"id"], nil);
    }
    Obj rule = result[@"recurrence"];
    if (obj(rule) && obj(rule[@"range"]) &&
        !has(rule[@"range"], @"recurrenceTimeZone"))
      rule[@"range"][@"recurrenceTimeZone"] =
          truth(record[@"originalStartTimeZone"])
              ? record[@"originalStartTimeZone"]
              : get(get(record, @"start", @{}), @"timeZone", null());
  } else if (eq(app, @"dates") &&
             contains(@[ @"occurrence", @"exception" ], record[@"type"]) &&
             truth(record[@"originalStart"])) {
    result[@"series"] = get(record, @"seriesMasterId", null());
    result[@"originalStart"] = record[@"originalStart"];
    result[@"exceptionsComplete"] = @YES;
    result[@"details"][@"originalStart"] = record[@"originalStart"];
  }
  Obj final=finishProjection(result, selection, f);if(eq(app,@"names"))memberReport(record,nil,final,changes);return final;
}
static void replace(NSXMLElement *root, NSXMLElement *node) {
  NSXMLElement *old = child(root, node.localName);
  if (old)
    [old detach];
  [root addChild:[node copy]];
}
Obj ewsProjection(NSXMLElement *entry, NSString *app, NSMutableArray *changes,
                  Obj selection) {
  Fields f(app, xid(entry), changes);
  NSXMLElement *base = [[NSXMLElement alloc] initWithName:entry.name
                                                      URI:entry.URI];
  [base addChild:[child(entry, @"ItemId") copy]];
  elem(base, typeNS, @"HasAttachments", @"false");
  std::function<Obj(NSXMLElement *)> mapper;
  if (eq(app, @"names")) {
    elem(base, typeNS, @"HasPicture", @"false");
    mapper = ewsContact;
  } else if (eq(app, @"dates")) {
    for (NSArray *p in @[
           @[ @"Subject", @"" ], @[ @"Start", xstr(entry, @"Start") ?: null() ],
           @[ @"End", xstr(entry, @"End") ?: null() ],
           @[ @"IsCancelled", @"false" ], @[ @"CalendarItemType", @"Single" ],
           @[ @"IsAllDayEvent", @"false" ], @[ @"ReminderIsSet", @"false" ]
         ]) {
      Obj v = p[1];
      if (contains(@[ @"Start", @"End" ], p[0]))
        v = normalTime(@{@"dateTime" : v, @"timeZone" : @"UTC"}, selection, f,
                       p[0])[@"dateTime"];
      elem(base, typeNS, p[0], v);
    }
    for (NSString *k in @[ @"StartTimeZone", @"EndTimeZone" ])
      if (child(entry, k))
        [base addChild:[child(entry, k) copy]];
    mapper = ewsEvent;
  } else {
    for (NSArray *p in @[
           @[ @"Subject", @"" ], @[ @"Status", @"NotStarted" ],
           @[ @"IsComplete", @"false" ], @[ @"PercentComplete", @"0" ],
           @[ @"Importance", @"Normal" ], @[ @"ReminderIsSet", @"false" ]
         ])
      elem(base, typeNS, p[0], p[1]);
    mapper = ewsTask;
  }
  NSArray *ordered = [children(entry)
      sortedArrayWithOptions:NSSortStable
             usingComparator:^NSComparisonResult(NSXMLElement *a,
                                                 NSXMLElement *b) {
               auto rank = [](NSString *k) {
                 return contains(@[ @"GivenName", @"Surname" ], k) ? 0
                        : eq(k, @"CompleteName")                   ? 1
                        : contains(@[ @"Subject", @"PostalAddressIndex" ], k)
                            ? 3
                            : 2;
               };
               int x = rank(a.localName), y = rank(b.localName);
               return x < y   ? NSOrderedAscending
                      : x > y ? NSOrderedDescending
                              : NSOrderedSame;
             }];
  for (NSXMLElement *node in ordered) {
    NSString *k = node.localName;
    if (eq(k, @"ItemId") ||
        contains(
            @[
              @"ReminderIsSet", @"ReminderDueBy", @"ReminderMinutesBeforeStart"
            ],
            k))
      continue;
    if (contains(
            words(
                @"Attachments HasAttachments HasPicture Photo ExtendedProperty "
                @"UserSMIMECertificate MSExchangeCertificate"),
            k)) {
      if (eq(k, @"Attachments")) {
        bool nonPhoto = false;
        for (NSXMLElement *a in children(node))
          if (!contains(@[ @"true", @"1" ], xstr(a, @"IsContactPhoto")) &&
              !eq(xstr(a, @"Name", @"").lowercaseString, @"contactpicture.jpg"))
            nonPhoto = true;
        if (nonPhoto)
          f.changed(k, @"Non-photo attachments omitted; other fields retained");
      }
      if (!contains(@[ @"HasPicture", @"Attachments", @"Photo" ], k) &&
          meaningful(xvalue(node)) &&
          !contains(@[ @"false", @"0" ], xstr(entry, k)))
        f.changed(k, @"No native field mapping; other fields retained");
      continue;
    }
    if (eq(app, @"dates") &&
        contains(words(@"Start End IsAllDayEvent IsCancelled CalendarItemType "
                       @"OriginalStart Recurrence ModifiedOccurrences "
                       @"DeletedOccurrences IsRecurring FirstOccurrence "
                       @"LastOccurrence"),
                 k))
      continue;
    if (eq(app, @"todos") &&
        contains(
            words(@"Status IsComplete PercentComplete IsRecurring Recurrence"),
            k))
      continue;
    if (eq(app, @"names") &&
        contains(@[ @"PhoneNumbers", @"EmailAddresses", @"PhysicalAddresses" ],
                 k)) {
      NSXMLElement *accepted = [[NSXMLElement alloc] initWithName:node.name
                                                              URI:node.URI];
      for (NSXMLNode *a in node.attributes)
        [accepted addAttribute:[a copy]];
      NSArray *members = children(node);
      auto memberKeys=[NSMutableSet set];
      for (NSUInteger i = 0; i < members.count; i++) {
        NSXMLElement *member = members[i];
        NSString *path = format(@"%@[%lu]", k, (unsigned long)i);
        try {
          require(eq(member.localName, @"Entry"),
                  @"Invalid record field value or type");
          NSString*memberKey=attr(member,@"Key");require(memberKey.length&&![memberKeys containsObject:memberKey],@"Duplicate or missing EWS member Key");[memberKeys addObject:memberKey];
          NSXMLElement *converted = [member copy];
          if (eq(k, @"PhysicalAddresses")) {
            for (NSXMLNode *c in [converted.children copy])
              [c detach];
            for (NSXMLElement *c in children(member)) {
              NSString *componentPath = format(@"%@.%@", path, c.localName);
              try {
                require(contains(
                            @[
                              @"Street", @"City", @"State", @"PostalCode",
                              @"CountryOrRegion"
                            ],
                            c.localName) &&
                            !children(c).count,
                        @"Invalid record field value or type");
                NSXMLElement *part = [c copy];
                part.stringValue = f.clean(xtext(c) ?: @"", componentPath);
                [converted addChild:part];
              } catch (const Error &e) {
                f.failed(componentPath, e);
              }
            }
          } else {
            require(!children(member).count && truth(xtext(member)),
                    @"Invalid record field value or type");
            converted.stringValue = f.clean(xtext(member), path);
          }
          NSXMLElement *candidate = [accepted copy];
          [candidate addChild:converted];
          NSXMLElement *trial = [base copy];
          replace(trial, candidate);
          mapper(trial);
          accepted = candidate;
        } catch (const Error &e) {
          f.failed(path, e);
        }
      }
      replace(base, accepted);
      continue;
    }
    NSXMLElement *trial = [base copy], *converted = [node copy];
    if (eq(k, @"Body")) {
      converted.stringValue = f.body(
          xtext(node) ?: @"", attr(node, @"BodyType") ?: @"Text", @"Body");
      for (NSXMLNode *a in [converted.attributes copy])
        [a detach];
      [converted addAttribute:[NSXMLNode attributeWithName:@"BodyType"
                                               stringValue:@"Text"]];
    } else if (!children(converted).count && truth(xtext(converted)))
      converted.stringValue = f.clean(xtext(converted), k);
    replace(trial, converted);
    try {
      mapper(trial);
    } catch (const Error &) {
      f.changed(k, @"Field cannot be mapped; other fields retained");
      continue;
    }
    base = trial;
  }
  NSXMLElement *trial = [base copy];
  for (NSString *k in
       @[ @"ReminderIsSet", @"ReminderDueBy", @"ReminderMinutesBeforeStart" ])
    if (child(entry, k))
      replace(trial, child(entry, k));
  Obj result;
  try {
    result = mapper(trial);
  } catch (const Error &) {
    f.changed(@"reminder", @"Invalid reminder fields; other fields retained");
    result = mapper(base);
  }
  if (eq(app, @"dates") &&
      contains(@[ @"true", @"1" ], xstr(entry, @"IsCancelled"))) {
    result[@"title"] = format(@"[已取消] %@", result[@"title"]);
    result[@"reminderEnabled"] = @NO;
  }
  if (eq(app, @"dates") &&
      contains(@[ @"true", @"1" ], xstr(entry, @"IsAllDayEvent"))) {
    NSString *where = attr(child(entry, @"StartTimeZone"), @"Id");
    NSTimeZone *z;
    try {
      z = zone(where);
    } catch (const Error &) {
      where = selection[@"zone"];
      z = zone(where);
      f.changed(@"allDay.timeZone",
                @"Unknown source zone; civil dates projected in confirmed "
                @"Newton zone",
                @"fallback");
    }
    Time start = instant(result[@"start"]), end = instant(result[@"end"]);
    Time startWall =
             start +
             [z secondsFromGMTForDate:[NSDate
                                          dateWithTimeIntervalSince1970:start]],
         endWall =
             end +
             [z secondsFromGMTForDate:[NSDate
                                          dateWithTimeIntervalSince1970:end]];
    result[@"reminderBase"] = result[@"start"];
    result[@"allDay"] = @YES;
    result[@"start"] = dateISO(startWall, true);
    result[@"end"] = dateISO(endWall, true);
    if ([result[@"end"] compare:result[@"start"]] != NSOrderedDescending) {
      result[@"end"] = dateISO(startWall + 86400, true);
      f.changed(@"end", @"All-day entry requires at least one civil day",
                @"converted");
    }
  }
  if (eq(app, @"todos")) {
    NSString *status = xstr(entry, @"Status", @"NotStarted");
    bool done = eq(status, @"Completed") ||
                contains(@[ @"true", @"1" ], xstr(entry, @"IsComplete"));
    result[@"status"] = done ? @"completed" : @"notStarted";
    result[@"isComplete"] = @(done);
    result[@"percentComplete"] = @(done ? 100 : 0);
    if (!contains(@[ @"NotStarted", @"Completed" ], status) ||
        !contains(@[ @"0", @"100", @"0.0", @"100.0" ],
                  xstr(entry, @"PercentComplete", @"0"))) {
      result[@"details"][@"sourceFields"] = [@{
        @"status" : status,
        @"percentComplete" : xstr(entry, @"PercentComplete") ?: null()
      } mutableCopy];
      f.changed(@"Status/PercentComplete",
                @"Intermediate progress retained as readable detail",
                @"converted");
    }
    if (child(entry, @"Recurrence"))
      result[@"details"][@"recurrence"] = xvalue(child(entry, @"Recurrence"));
  }
  if (eq(app, @"dates") &&
      eq(xstr(entry, @"CalendarItemType"), @"RecurringMaster")) {
    try {
      result[@"recurrence"] = ewsRecurrence(child(entry, @"Recurrence"));
      if (child(entry, @"StartTimeZone"))
        result[@"recurrence"][@"range"][@"recurrenceTimeZone"] =
            attr(child(entry, @"StartTimeZone"), @"Id") ?: null();
    } catch (const Error &e) {
      f.failed(@"Recurrence", e);
      ensure(ensure(result, @"details"), @"sourceFields")[@"Recurrence"] =
          xvalue(child(entry, @"Recurrence"));
    }
  } else if (eq(app, @"dates") &&
             contains(@[ @"Occurrence", @"Exception" ],
                      xstr(entry, @"CalendarItemType")) &&
             truth(xstr(entry, @"OriginalStart"))) {
    result[@"series"] = xstr(entry, @"UID") ?: null();
    result[@"originalStart"] = xstr(entry, @"OriginalStart");
    result[@"exceptionsComplete"] = @YES;
    result[@"details"][@"originalStart"] = xstr(entry, @"OriginalStart");
  }
  if (eq(app, @"dates")) {
    auto zones = dict();
    for (NSString *k in
         @[ @"StartTimeZone", @"EndTimeZone", @"MeetingTimeZone" ]) {
      NSXMLElement *x = child(entry, k);
      if (x) {
        auto a = dict();
        for (NSXMLNode *attr in x.attributes)
          a[attr.name] = attr.stringValue;
        zones[k] = a;
      }
    }
    if (zones.count)
      result[@"details"][@"sourceZone"] = zones;
  }
  Obj final=finishProjection(result, selection, f);if(eq(app,@"names"))memberReport(nil,entry,final,changes);return final;
}
Obj ewsRecurrence(NSXMLElement *node) {
  need(node, @"Recurring master has no recurrence detail");
  NSDictionary *patterns = @{
    @"DailyRecurrence" : @"daily",
    @"WeeklyRecurrence" : @"weekly",
    @"AbsoluteMonthlyRecurrence" : @"absoluteMonthly",
    @"RelativeMonthlyRecurrence" : @"relativeMonthly",
    @"AbsoluteYearlyRecurrence" : @"absoluteYearly",
    @"RelativeYearlyRecurrence" : @"relativeYearly"
  };
  NSArray *months = words(@"January February March April May June July August "
                          @"September October November December");
  Obj r = [@{@"pattern" : dict(), @"range" : dict()} mutableCopy];
  for (NSXMLElement *c in children(node)) {
    NSString *k = c.localName;
    if (patterns[k]) {
      Obj p = r[@"pattern"];
      p[@"type"] = patterns[k];
      NSString *interval = xstr(c, @"Interval");
      p[@"interval"] = interval ? @([interval longLongValue]) : @1;
      for (NSArray *m in @[
             @[ @"DayOfMonth", @"dayOfMonth" ], @[ @"Month", @"month" ],
             @[ @"DayOfWeekIndex", @"index" ]
           ]) {
        NSString *v = xstr(c, m[0]);
        if (v.length) {
          if (eq(m[0], @"Month")) {
            NSUInteger i = [months indexOfObject:v];
            need(i != NSNotFound, @"Invalid recurrence month");
            p[m[1]] = @(i + 1);
          } else if (eq(m[0], @"DayOfMonth"))
            p[m[1]] = @(v.longLongValue);
          else
            p[m[1]] = v.lowercaseString;
        }
      }
      NSString *days = xstr(c, @"DaysOfWeek");
      if (days.length) {
        auto d = list();
        for (NSString *s in [days componentsSeparatedByCharactersInSet:
                                      NSCharacterSet.whitespaceCharacterSet])
          if (s.length)
            [d addObject:s.lowercaseString];
        p[@"daysOfWeek"] = d;
      }
    } else {
      r[@"range"] = [@{
        @"type" : get(@{
          @"NoEndRecurrence" : @"noEnd",
          @"EndDateRecurrence" : @"endDate",
          @"NumberedRecurrence" : @"numbered"
        },
                      k, k)
      } mutableCopy];
      for (NSXMLNode *n in children(c)) {
        NSString *name = n.localName;
        need(name.length, @"Invalid recurrence field");
        NSString *key =
            format(@"%@%@", [[name substringToIndex:1] lowercaseString],
                   [name substringFromIndex:1]);
        r[@"range"][key] = xtext(n) ?: null();
      }
    }
  }
  return r;
}
} // namespace ubx
