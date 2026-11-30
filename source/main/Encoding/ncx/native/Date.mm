// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Date.h"
#include <algorithm>
#include <unicode/utypes.h>
// ICU's calendar header is omitted from Apple's SDK, but this stable C ABI
// is exported by the SDK's libicucore. Use the system CLDR world mapping.
// https://unicode-org.github.io/icu-docs/apidoc/released/icu4c/ucal_8h.html
extern "C" int32_t ucal_getTimeZoneIDForWindowsID(const UChar *, int32_t,
                                                const char *, UChar *, int32_t,
                                                UErrorCode *);
namespace ubx {
NSString *zoneName(Obj name) {
  need(str(name), @"unknown time zone");
  NSDictionary *a = @{
    @"China Standard Time" : @"Asia/Shanghai",
    @"Eastern Standard Time" : @"America/New_York",
    @"tzone://Microsoft/Utc" : @"UTC",
    @"Greenwich Standard Time" : @"Atlantic/Reykjavik"
  };
  if (a[name])
    return a[name];
  if ([NSTimeZone timeZoneWithName:name] || [name length] > 128)
    return name;
  std::vector<UChar> source([name length]);
  [name getCharacters:source.data() range:NSMakeRange(0, [name length])];
  UChar output[256];
  UErrorCode error = U_ZERO_ERROR;
  int32_t length = ucal_getTimeZoneIDForWindowsID(source.data(), (int32_t)source.size(),
                                                nullptr, output, 256, &error);
  if (U_SUCCESS(error) && length > 0 && length <= 256)
    return [[NSString alloc] initWithCharacters:output length:length];
  return name;
}
NSTimeZone *zone(Obj name) {
  NSTimeZone *z = [NSTimeZone timeZoneWithName:zoneName(name)];
  need(z != nil, @"unknown time zone");
  return z;
}
Civil civil(Time wall) {
  time_t value = wall;
  tm t = {};
  need(gmtime_r(&value, &t) != nullptr, @"native date range");
  return {t.tm_year + 1900, t.tm_mon + 1, t.tm_mday, t.tm_hour,
          t.tm_min,         t.tm_sec,     t.tm_wday};
}
Time makeCivil(int y, int m, int d, int h, int minute, int second) {
  need(y >= 1 && y <= 9999 && m >= 1 && m <= 12 && d >= 1 && d <= 31 &&
           h >= 0 && h <= 23 && minute >= 0 && minute <= 59 && second >= 0 &&
           second <= 59,
       @"invalid calendar date");
  tm t = {};
  t.tm_year = y - 1900;
  t.tm_mon = m - 1;
  t.tm_mday = d;
  t.tm_hour = h;
  t.tm_min = minute;
  t.tm_sec = second;
  time_t value = timegm(&t);
  Civil c = civil(value);
  need(c.year == y && c.month == m && c.day == d && c.hour == h &&
           c.minute == minute && c.second == second,
       @"invalid calendar date");
  return value;
}
NSString *dateISO(Time wall, bool dateOnly, bool seconds) {
  auto c = civil(wall);
  if (dateOnly)
    return format(@"%04d-%02d-%02d", c.year, c.month, c.day);
  return seconds ? format(@"%04d-%02d-%02dT%02d:%02d:%02d", c.year, c.month,
                          c.day, c.hour, c.minute, c.second)
                 : format(@"%04d-%02d-%02dT%02d:%02d", c.year, c.month, c.day,
                          c.hour, c.minute);
}
Parsed parseISO(Obj value, bool minuteOnly) {
  NSString *s = string(value);
  static NSRegularExpression *r;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    r = [NSRegularExpression
        regularExpressionWithPattern:
            @"^([0-9]{4})-([0-9]{2})-([0-9]{2})(?:[T "
            @"]([0-9]{2})(?::?([0-9]{2}))?(?::?([0-9]{2}))?(?:\\.([0-9]+))?)?("
            @"Z|[+-][0-9]{2}:?[0-9]{2})?$"
                             options:0
                               error:NULL];
  });
  NSTextCheckingResult *m = [r firstMatchInString:s
                                          options:0
                                            range:NSMakeRange(0, s.length)];
  need(m != nil, @"invalid ISO date/time");
  auto part = [&](int i) -> NSString * {
    NSRange p = [m rangeAtIndex:i];
    return p.location == NSNotFound ? @"" : [s substringWithRange:p];
  };
  int sec = part(6).intValue;
  if (minuteOnly) {
    need(sec == 0, @"sub-minute precision");
    NSString *f = part(7);
    need(!f.length ||
             [f rangeOfCharacterFromSet:
                     [[NSCharacterSet characterSetWithCharactersInString:@"0"]
                         invertedSet]]
                     .location == NSNotFound,
         @"sub-minute precision");
  }
  NSString *o = part(8);
  int offset = 0;
  if (o.length && !eq(o, @"Z")) {
    NSString *v = [o stringByReplacingOccurrencesOfString:@":" withString:@""];
    int h = [[v substringWithRange:NSMakeRange(1, 2)] intValue],
        min = [[v substringWithRange:NSMakeRange(3, 2)] intValue];
    need(h < 24 && min < 60, @"invalid UTC offset");
    offset = (h * 60 + min) * 60 * ([v hasPrefix:@"-"] ? -1 : 1);
  }
  return {makeCivil(part(1).intValue, part(2).intValue, part(3).intValue,
                    part(4).intValue, part(5).intValue, sec),
          bool(o.length), offset};
}
static int offsetAt(NSTimeZone *z, Time value) {
  return (int)[z
      secondsFromGMTForDate:[NSDate dateWithTimeIntervalSince1970:value]];
}
Time instant(Obj text, Obj where) {
  auto p = parseISO(text);
  if (p.offset) {
    Time value = p.wall - p.secondsEast;
    if (!none(where)) {
      NSTimeZone *z = zone(where);
      need(offsetAt(z, value) == p.secondsEast, @"zone/offset mismatch");
    }
    return value;
  }
  need(!none(where), @"missing time zone");
  NSTimeZone *z = zone(where);
  std::set<int> offsets;
  for (Time delta :
       {-172800LL, -43200LL, 0LL, 43200LL, 172800LL, -15811200LL, 15811200LL})
    offsets.insert(offsetAt(z, p.wall + delta));
  std::set<Time> matches;
  for (int off : offsets) {
    Time value = p.wall - off;
    if (offsetAt(z, value) == off)
      matches.insert(value);
  }
  need(matches.size() == 1, @"ambiguous/nonexistent local time");
  return *matches.begin();
}
long long minute(Time wall) {
  need(wall % 60 == 0, @"sub-minute precision");
  long long m = (wall - epoch) / 60;
  need(m > 0 && m < 97829280, @"native date range");
  return m;
}
long long day(Obj value) {
  if (obj(value)) {
    need(keys(value, @[ @"dateTime", @"timeZone" ], true), @"due date fields");
    zone(value[@"timeZone"]);
    value = value[@"dateTime"];
  }
  need(str(value), @"undated task/date unsupported");
  auto p = parseISO(value);
  Civil c = civil(p.wall);
  need(c.hour == 0 && c.minute == 0 && c.second == 0,
       @"civil date contains clock time");
  return minute(p.wall);
}
std::pair<long long, int> project(Time value, Obj where) {
  NSTimeZone *z = zone(where);
  int off = offsetAt(z, value);
  Time wall = value + off;
  need(instant(dateISO(wall, false, true), where) == value,
       @"ambiguous/nonexistent local time");
  return {minute(wall), off};
}
Time now() {
#ifdef UBX_NATIVE_TEST
  NSString *s = NSProcessInfo.processInfo.environment[@"UBX_NATIVE_TEST_NOW"];
  if (s.length) {
    auto p = parseISO(s, false);
    return p.wall - p.secondsEast;
  }
#endif
  return (Time)NSDate.date.timeIntervalSince1970;
}
NSString *today(Obj where) {
  NSTimeZone *z = zone(where);
  Time n = now();
  return dateISO(n + offsetAt(z, n), true);
}
static NSArray *weekdays() {
  return @[
    @"sunday", @"monday", @"tuesday", @"wednesday", @"thursday", @"friday",
    @"saturday"
  ];
}
static int monthLength(int y, int m) {
  if (m == 12)
    return int((makeCivil(y + 1, 1, 1) - makeCivil(y, m, 1)) / 86400);
  return int((makeCivil(y, m + 1, 1) - makeCivil(y, m, 1)) / 86400);
}
static bool matches(Time value, Time anchor, Obj pattern, bool source = false) {
  Civil d = civil(value), a = civil(anchor);
  NSString *t = sget(pattern, @"type");
  long long interval = has(pattern, @"interval") ? iv(pattern[@"interval"]) : 1;
  need(interval > 0, @"recurrence interval");
  NSArray *days = get(pattern, @"daysOfWeek", @[]);
  if (eq(t, @"daily"))
    return ((value - anchor) / 86400) % interval == 0;
  if (eq(t, @"weekly")) {
    long long delta = (value - anchor) / 86400;
    long long weeks =
        source ? delta / 7 : (delta + ((a.weekday + 6) % 7) + 1) / 7;
    return weeks % interval == 0 && contains(days, weekdays()[d.weekday]);
  }
  if (eq(t, @"absoluteMonthly"))
    return ((d.year * 12 + d.month - a.year * 12 - a.month) % interval == 0) &&
           d.day == iv(pattern[@"dayOfMonth"]);
  if (eq(t, @"absoluteYearly"))
    return (d.year - a.year) % interval == 0 &&
           d.month == iv(pattern[@"month"]) &&
           d.day == iv(pattern[@"dayOfMonth"]);
  if (eq(t, @"relativeMonthly") || eq(t, @"relativeYearly")) {
    if (eq(t, @"relativeYearly") && d.month != iv(pattern[@"month"]))
      return false;
    if (!contains(days, weekdays()[d.weekday]))
      return false;
    NSString *i = pattern[@"index"];
    if (eq(i, @"last"))
      return d.day + 7 > monthLength(d.year, d.month);
    NSDictionary *indices =
        @{@"first" : @1,
          @"second" : @2,
          @"third" : @3,
          @"fourth" : @4};
    need(indices[i], @"recurrence index");
    return (d.day - 1) / 7 + 1 == [indices[i] intValue];
  }
  throw Error(@"recurrence pattern cannot be scheduled natively");
}
Obj recurrence(Obj rule, long long start) {
  need(obj(rule) && obj(rule[@"pattern"]) && obj(rule[@"range"]),
       @"recurrence structure");
  Obj p = rule[@"pattern"], span = rule[@"range"];
  NSString *t = p[@"type"];
  long long interval = has(p, @"interval") ? iv(p[@"interval"]) : 1;
  need(interval > 0, @"recurrence interval");
  NSArray *days = get(p, @"daysOfWeek", @[]);
  need(arr(days), @"recurrence weekdays");
  int mask = 0;
  auto seen = [NSMutableSet set];
  for (Obj d in days) {
    NSString *s = string(d).lowercaseString;
    NSUInteger index = [weekdays() indexOfObject:s];
    need(index != NSNotFound, @"recurrence weekday");
    if (![seen containsObject:d])
      mask += 1 << index;
    [seen addObject:d];
  }
  long long kind = -1, info = 0;
  if (eq(t, @"daily") && interval <= 255) {
    kind = 4;
    info = (start / 1440) * 256 + interval;
  } else if (eq(t, @"weekly") && interval == 1 && mask) {
    kind = 0;
    info = mask * 32 + 31;
  } else if (eq(t, @"weekly") && days.count == 1 && interval * 7 <= 255) {
    kind = 4;
    info = (start / 1440) * 256 + interval * 7;
  } else if (eq(t, @"absoluteMonthly") && interval == 1) {
    kind = 2;
    info = [p[@"dayOfMonth"] longLongValue];
  } else if (eq(t, @"absoluteYearly") && interval == 1) {
    kind = 3;
    info = [p[@"month"] longLongValue] * 256 + [p[@"dayOfMonth"] longLongValue];
  } else if (contains(@[ @"relativeMonthly", @"relativeYearly" ], t) &&
             interval == 1 && days.count == 1) {
    kind = eq(t, @"relativeMonthly") ? 1 : 7;
    Obj index = @{
      @"first" : @1,
      @"second" : @2,
      @"third" : @4,
      @"fourth" : @8,
      @"last" : @16
    }[p[@"index"]];
    need(index, @"recurrence index");
    info = mask * 32 + [index intValue];
    if (kind == 7)
      info += [p[@"month"] longLongValue] * 4096;
  }
  need(kind >= 0, @"recurrence pattern cannot be scheduled natively");
  long long stop = 97829280;
  if (eq(span[@"type"], @"endDate")) {
    NSString *s = string(span[@"endDate"]);
    need(s.length >= 10, @"recurrence end date");
    stop = day([s substringToIndex:10]) + 1439;
  } else if (eq(span[@"type"], @"numbered")) {
    long long count = [span[@"numberOfOccurrences"] longLongValue];
    need(count > 0, @"recurrence count");
    Time first = epoch + (start / 1440) * 86400, current = first;
    long long matched = 0;
    bool done = false;
    while (civil(current).year < 2090) {
      if (matches(current, first, p))
        matched++;
      if (matched == count) {
        stop = day(dateISO(current, true)) + 1439;
        done = true;
        break;
      }
      current += 86400;
    }
    need(done, @"recurrence count exceeds native date range");
  }
  need(stop >= start && info <= 16777215, @"recurrence native bounds");
  return @[ @(kind), @(info), @(stop) ];
}
NSString *sourceZoneForRule(Obj r, NSString *where) {
  Obj span = get(r[@"recurrence"], @"range", @{}),
      details = get(get(r, @"details", @{}), @"sourceZone", @{});
  Obj legacy = nil;
  if (obj(details))
    legacy=get(details,@"originalStart")?:get(get(details,@"StartTimeZone",@{}),@"Id")?:get(details,@"start");
  return get(span,@"recurrenceTimeZone")?:legacy?:get(r,@"sourceZone")?:where;
}
Series seriesProject(Obj r, NSString *where) {
  Obj rule = r[@"recurrence"];
  need(obj(rule) && obj(rule[@"pattern"]) && obj(rule[@"range"]),
       @"recurrence structure");
  NSString *srcName = sourceZoneForRule(r, where);
  zone(srcName);
  NSTimeZone *src = zone(srcName), *dst = zone(where);
  Obj p = rule[@"pattern"], span = rule[@"range"];
  if ([r[@"allDay"] boolValue]) {
    NSArray *v = recurrence(rule, day(r[@"start"]));
    return {[v[0] intValue],
            [v[1] longLongValue],
            [v[2] longLongValue],
            srcName,
            0,
            0,
            false};
  }
  Time first = instant(r[@"start"], r[@"sourceZone"]),
       last = instant(r[@"end"], get(r, @"endZone", r[@"sourceZone"]));
  Time wall = first + offsetAt(src, first),
       wallEnd = last + offsetAt(src, last);
  auto position = project(first, where), ending = project(last, where);
  need(position.second == ending.second,
       @"recurrence duration crosses target DST");
  Civil clock = civil(wall);
  need(contains(@[ @"noEnd", @"endDate", @"numbered" ], span[@"type"]),
       @"recurrence range type");
  if (eq(p[@"type"], @"weekly") && [get(p, @"interval", @1) intValue] > 1)
    need(contains(get(p, @"daysOfWeek", @[]), weekdays()[clock.weekday]),
         @"native interval anchor differs from first source occurrence");
  Time anchor = makeCivil(clock.year, clock.month, clock.day);
  if (truth(span[@"startDate"])) {
    NSString *s = string(span[@"startDate"]);
    need(s.length >= 10, @"recurrence start date");
    Time start = parseISO([s substringToIndex:10]).wall;
    need(start <= anchor, @"recurrence range begins after its native anchor");
  }
  if (eq(zoneName(srcName), zoneName(where))) {
    NSArray *v = recurrence(rule, position.first);
    Series result{[v[0] intValue],
                  [v[1] longLongValue],
                  [v[2] longLongValue],
                  srcName,
                  clock.hour,
                  clock.minute,
                  false};
    for (Obj value in get(r, @"cancelledOccurrences", @[]))
      if (str(value) && [value length] >= 10) {
        NSString *tail = [value substringFromIndex:[value length] - 10];
        bool date = false;
        try {
          parseISO(tail);
          date = true;
        } catch (const Error &) {
        }
        if (date)
          cancelKey(r, value, where, result);
      }
    return result;
  }
  recurrence(
      @{@"pattern" : p,
        @"range" : @{@"type" : @"noEnd"}},
      position.first);
  Time end = epoch + 97829280LL * 60;
  Time until = end + 2 * 86400;
  long long count = 0;
  if (eq(span[@"type"], @"endDate")) {
    NSString *s = string(span[@"endDate"]);
    need(s.length >= 10, @"recurrence end date");
    day([s substringToIndex:10]);
    until = parseISO([s substringToIndex:10]).wall;
  } else if (eq(span[@"type"], @"numbered")) {
    count = [span[@"numberOfOccurrences"] longLongValue];
    need(count > 0, @"recurrence count");
  }
  auto candidate = (NSMutableDictionary *)copy(p);
  std::vector<Time> expected;
  int shift = INT_MAX;
  long long found = 0;
  Time targetStart = epoch + position.first * 60;
  Civil targetClock = civil(targetStart);
  bool finiteDone = !count;
  for (Time date = anchor; date <= until; date += 86400) {
    if (!matches(date, anchor, p, true))
      continue;
    found++;
    Time local = date + clock.hour * 3600 + clock.minute * 60;
    Time value = instant(dateISO(local, false, true), srcName),
         target = value + offsetAt(dst, value);
    Civil tc = civil(target);
    Time targetDay = makeCivil(tc.year, tc.month, tc.day);
    if (targetDay >= end) {
      need(eq(span[@"type"], @"noEnd"),
           @"finite recurrence exceeds native date range");
      break;
    }
    auto pos = project(value, where),
         finish = project(
             instant(dateISO(local + (wallEnd - wall), false, true), srcName),
             where);
    need(tc.hour == targetClock.hour && tc.minute == targetClock.minute &&
             finish.first - pos.first == ending.first - position.first,
         @"recurrence timezone changes its native clock/duration; readable "
         @"rule retained");
    int delta = int((targetDay - date) / 86400);
    need(shift == INT_MAX || shift == delta,
         @"recurrence timezone changes its native date shift");
    if (shift == INT_MAX) {
      shift = delta;
      if (shift) {
        if (p[@"daysOfWeek"]) {
          auto days = list();
          for (NSString *d in p[@"daysOfWeek"]) {
            NSUInteger i = [weekdays() indexOfObject:d.lowercaseString];
            need(i != NSNotFound, @"recurrence weekday");
            [days addObject:weekdays()[(int(i) + shift + 7) % 7]];
          }
          candidate[@"daysOfWeek"] = days;
        }
        if (eq(p[@"type"], @"absoluteMonthly"))
          candidate[@"dayOfMonth"] = @(tc.day);
        if (eq(p[@"type"], @"absoluteYearly")) {
          candidate[@"month"] = @(tc.month);
          candidate[@"dayOfMonth"] = @(tc.day);
        }
        if (eq(p[@"type"], @"relativeYearly"))
          candidate[@"month"] = @(tc.month);
      }
    }
    expected.push_back(targetDay);
    if (count && found == count) {
      finiteDone = true;
      break;
    }
  }
  need(finiteDone, @"recurrence count exceeds native date range");
  need(!expected.empty(), @"recurrence has no representable occurrence");
  Time lastDay = eq(span[@"type"], @"noEnd") ? end - 86400 : expected.back();
  NSArray *v = recurrence(
      @{@"pattern" : candidate,
        @"range" : @{@"type" : @"noEnd"}},
      position.first);
  int kind = [v[0] intValue];
  long long info = [v[1] longLongValue];
  std::vector<Time> actual;
  Time targetDay =
      makeCivil(targetClock.year, targetClock.month, targetClock.day);
  if (kind == 4) {
    for (Time d = targetDay; d <= lastDay; d += (info % 256) * 86400)
      actual.push_back(d);
  } else
    for (Time d = targetDay; d <= lastDay; d += 86400)
      if (matches(d, targetDay, candidate, true))
        actual.push_back(d);
  need(actual == expected, @"recurrence calendar pattern cannot be represented "
                           @"after timezone conversion");
  long long stop = eq(span[@"type"], @"noEnd")
                       ? 97829280
                       : day(dateISO(lastDay, true)) + 1439;
  need(stop >= position.first, @"recurrence ends before its native start");
  Series result{kind, info, stop, srcName, clock.hour, clock.minute, true};
  for (Obj value in get(r, @"cancelledOccurrences", @[]))
    if (str(value) && [value length] >= 10) {
      bool valid = false;
      try {
        parseISO([value substringFromIndex:[value length] - 10]);
        valid = true;
      } catch (const Error &) {
      }
      if (valid)
        cancelKey(r, value, where, result);
    }
  return result;
}
long long originalKey(Obj r, NSString *value, NSString *where,
                      const Series &p) {
  Time t = instant(value);
  return [r[@"allDay"] boolValue]
             ? day(dateISO(t + offsetAt(zone(p.sourceZone), t), true))
             : project(t, where).first;
}
long long cancelKey(Obj r, NSString *value, NSString *where, const Series &p) {
  need(str(value) && value.length >= 10,
       @"cancelled occurrence date unavailable");
  NSString *s = [value substringFromIndex:value.length - 10];
  Time d = parseISO(s).wall;
  Time t = instant(dateISO(d + p.hour * 3600 + p.minute * 60, false, true),
                   p.sourceZone);
  need(eq(dateISO(t, true), s), @"date-only cancellation timezone is "
                                @"ambiguous; readable series retained");
  return [r[@"allDay"] boolValue] ? day(s) : project(t, where).first;
}
} // namespace ubx
