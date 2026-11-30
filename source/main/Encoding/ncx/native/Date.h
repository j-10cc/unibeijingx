// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#pragma once
#import "Support.h"
#include <ctime>
namespace ubx {
using Time = long long;
constexpr Time epoch = -2082844800LL;
struct Civil {
  int year, month, day, hour, minute, second, weekday;
};
struct Parsed {
  Time wall;
  bool offset;
  int secondsEast;
};
NSString *zoneName(Obj name);
NSTimeZone *zone(Obj name);
Civil civil(Time wall);
Time makeCivil(int y, int m, int d, int h = 0, int minute = 0, int second = 0);
NSString *dateISO(Time wall, bool dateOnly = false, bool seconds = false);
Parsed parseISO(Obj text, bool minuteOnly = true);
Time instant(Obj text, Obj where = nil);
long long minute(Time wall);
long long day(Obj value);
std::pair<long long, int> project(Time instant, Obj where);
Time now();
NSString *today(Obj where);
Obj recurrence(Obj rule, long long start);
struct Series {
  int kind;
  long long info, stop;
  __strong NSString *sourceZone;
  int hour, minute;
  bool changed;
};
Series seriesProject(Obj record, NSString *where);
NSString *sourceZoneForRule(Obj record, NSString *where);
long long originalKey(Obj record, NSString *value, NSString *where,
                      const Series &projection);
long long cancelKey(Obj record, NSString *value, NSString *where,
                    const Series &projection);
} // namespace ubx
