// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Source.h"
#import <Cocoa/Cocoa.h>
#import <Security/Security.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>
namespace ubx {
static Obj cloud(Obj config) {
  NSDictionary *c = @{
    @"global" : @[
      @"https://graph.microsoft.com/v1.0", @"https://login.microsoftonline.com"
    ],
    @"usgov" : @[
      @"https://graph.microsoft.us/v1.0", @"https://login.microsoftonline.us"
    ],
    @"usgovdod" : @[
      @"https://dod-graph.microsoft.us/v1.0",
      @"https://login.microsoftonline.us"
    ],
    @"china" : @[
      @"https://microsoftgraph.chinacloudapi.cn/v1.0",
      @"https://login.chinacloudapi.cn"
    ]
  };
  Obj v = c[get(config, @"cloud", @"global")];
  require(v, @"Unknown Graph cloud");
  return v;
}
static bool pattern(Obj value, NSString *regex) {
  if (!str(value))
    return false;
  NSRegularExpression *r =
      [NSRegularExpression regularExpressionWithPattern:regex
                                                options:0
                                                  error:NULL];
  return [r numberOfMatchesInString:value
                            options:0
                              range:NSMakeRange(0, [value length])] == 1;
}
GraphAuth::GraphAuth(Obj c, NSArray *a) : config(c), apps(a) {
  Obj endpoints = cloud(c);
  base = endpoints[0];
  NSString *tenant = get(c, @"tenant", @"");
  require(pattern(tenant, @"^[A-Za-z0-9.-]+$") &&
              !contains(@[ @".", @".." ], tenant),
          @"Graph tenant is required");
  require(pattern(get(c, @"clientId", @""), @"^[0-9a-fA-F-]{36}$"),
          @"Graph public-client ID is required");
  authority = format(@"%@/%@/oauth2/v2.0", endpoints[1], tenant);
  key = format(@"graph:%@:%@:%@:%@", c[@"account"], c[@"clientId"],
               get(c, @"cloud", @"global"), tenant);
  require(!(eq(c[@"cloud"], @"china") && contains(a, @"todos")),
          @"Graph To Do is unavailable in the China cloud", @"capability");
  NSString *resource =
      [base substringToIndex:[base rangeOfString:@"/" options:NSBackwardsSearch]
                                 .location];
  auto s = list();
  [s addObject:format(@"%@/User.Read", resource)];
  for (NSString *app in a) {
    NSString *permission = eq(app, @"names")   ? @"Contacts.Read"
                           : eq(app, @"dates") ? @"Calendars.Read"
                           : isTrue(c[@"taskExtensionsReadConsent"])
                               ? @"Tasks.ReadWrite"
                               : @"Tasks.Read";
    [s addObject:format(@"%@/%@", resource, permission)];
  }
  scopes = s;
#ifdef UBX_NATIVE_TEST
  if (str(testState[@"base"]))
    base = testState[@"base"];
#endif
}
static void validateGrant(Obj result, NSArray *scopes) {
  require(str(result[@"access_token"]) && [result[@"access_token"] length] &&
              eq([sget(result, @"token_type") lowercaseString], @"bearer"),
          @"OAuth returned no bearer access token", @"login-required");
  auto granted = [NSMutableSet set];
  for (NSString *s in [sget(result, @"scope")
           componentsSeparatedByCharactersInSet:NSCharacterSet
                                                    .whitespaceCharacterSet])
    if (s.length)
      [granted addObject:s.lastPathComponent.lowercaseString];
  for (NSString *s in scopes) {
    NSString *permission = s.lastPathComponent.lowercaseString;
    bool ok = [granted containsObject:permission];
    if ([permission hasSuffix:@".read"])
      ok |= [granted
          containsObject:[[permission substringToIndex:permission.length - 5]
                             stringByAppendingString:@".readwrite"]];
    require(ok, @"Consent does not include all selected source permissions",
            @"login-required");
  }
}
Obj GraphAuth::save(Obj result, Obj previous) {
  validateGrant(result, scopes);
  auto value = (NSMutableDictionary *)copy(previous ?: @{});
  [value addEntriesFromDictionary:result];
  require(integer(result[@"expires_in"]) && iv(result[@"expires_in"]) > 0,
          @"Invalid OAuth expiry", @"protocol");
  value[@"expires_at"] =
      @(NSDate.date.timeIntervalSince1970 + iv(result[@"expires_in"]));
  keyPut(key, value);
  return value;
}
Obj GraphAuth::exchange(Obj fields, Obj previous) {
  auto f = (NSMutableDictionary *)copy(fields);
  f[@"client_id"] = config[@"clientId"];
  f[@"scope"] = [[scopes arrayByAddingObject:@"offline_access"]
      componentsJoinedByString:@" "];
  Response r =
      request(@"POST", [authority stringByAppendingString:@"/token"],
              @{@"Content-Type" : @"application/x-www-form-urlencoded"},
              [urlForm(f) dataUsingEncoding:NSUTF8StringEncoding]);
  require(r.status == 200, @"Graph sign-in or refresh failed; sign in again",
          @"login-required");
  return save(jsonResponse(r), previous);
}
NSString *GraphAuth::token(bool force) {
#ifdef UBX_NATIVE_TEST
  if (isTrue(testState[@"fakeAuth"])) {
    Obj r = testRPC(@{@"operation" : @"token", @"force" : @(force)});
    return string(r[@"token"]);
  }
#endif
  Obj value = keyGet(key);
  require(truth(value), @"Graph account is not signed in; run login first",
          @"login-required");
  if (!force && [get(value, @"expires_at", @0) doubleValue] >
                    NSDate.date.timeIntervalSince1970 + 90) {
    validateGrant(value, scopes);
    return value[@"access_token"];
  }
  require(truth(value[@"refresh_token"]), @"Graph account requires sign-in",
          @"login-required");
  return exchange(@{
    @"grant_type" : @"refresh_token",
    @"refresh_token" : value[@"refresh_token"]
  },
                  value)[@"access_token"];
}
void GraphAuth::bind(Obj identifier) {
  require(str(identifier) && [identifier length],
          @"Graph account identity missing", @"protocol");
#ifdef UBX_NATIVE_TEST
  if (isTrue(testState[@"fakeAuth"])) {
    testRPC(@{@"operation" : @"bind", @"id" : identifier});
    return;
  }
#endif
  auto value = (NSMutableDictionary *)copy(keyGet(key));
  require(value, @"Graph sign-in missing", @"login-required");
  require(!truth(value[@"user_id"]) || eq(value[@"user_id"], identifier),
          @"Graph login changed to another account; use a separate source "
          @"configuration",
          @"account-mismatch");
  value[@"user_id"] = identifier;
  keyPut(key, value);
}
static void browser(NSString *url) {
#ifdef UBX_NATIVE_TEST
  if (testState) {
    testRPC(@{@"operation" : @"browser", @"url" : url});
    return;
  }
#endif
  require([NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:url]],
          @"Could not open system browser", @"login-required");
}
static NSString *randomURL(size_t bytes) {
  auto data = [NSMutableData dataWithLength:bytes];
  require(SecRandomCopyBytes(kSecRandomDefault, bytes, data.mutableBytes) ==
              errSecSuccess,
          @"Could not create OAuth challenge", @"login-required");
  NSString *s = [data base64EncodedStringWithOptions:0];
  return [[[s stringByReplacingOccurrencesOfString:@"+" withString:@"-"]
      stringByReplacingOccurrencesOfString:@"/"
                                withString:@"_"]
      stringByReplacingOccurrencesOfString:@"="
                                withString:@""];
}
void GraphAuth::login(NSString *notice, bool device) {
  NSString *scoped = [[scopes arrayByAddingObject:@"offline_access"]
      componentsJoinedByString:@" "];
  Obj headers = @{@"Content-Type" : @"application/x-www-form-urlencoded"};
  if (device) {
    Response response = request(
        @"POST", [authority stringByAppendingString:@"/devicecode"], headers,
        [urlForm(@{@"client_id" : config[@"clientId"], @"scope" : scoped})
            dataUsingEncoding:NSUTF8StringEncoding]);
    require(response.status == 200,
            @"Application does not allow device-code login", @"login-required");
    Obj r = jsonResponse(response);
    for (NSString *k in @[ @"device_code", @"user_code", @"verification_uri" ])
      require(str(r[k]) && [r[k] length],
              @"Device authorization response incomplete", @"protocol");
    long long expiry = iv(r[@"expires_in"]),
              interval = iv(get(r, @"interval", @5));
    require(expiry > 0 && expiry <= 1800 && interval >= 1 && interval <= 60,
            @"Device authorization expiry/interval invalid", @"protocol");
    NSString *uri = r[@"verification_uri"];
    NSURLComponents *u = https(uri);
    require(contains(
                @[
                  @"microsoft.com", @"www.microsoft.com",
                  @"login.microsoft.com", @"login.microsoftonline.com",
                  @"login.microsoftonline.us", @"login.chinacloudapi.cn"
                ],
                u.host),
            @"Device verification left Microsoft login", @"protocol");
    if (notice)
      atomicWrite(
          notice,
          jsonData(@{@"verificationUri" : uri, @"userCode" : r[@"user_code"]}));
    browser(uri);
    Time deadline = now() + expiry;
    Obj fields = @{
      @"grant_type" : @"urn:ietf:params:oauth:grant-type:device_code",
      @"client_id" : config[@"clientId"],
      @"device_code" : r[@"device_code"]
    };
    while (now() < deadline) {
      delay(interval);
      if (now() >= deadline)
        break;
      Response result = request(
          @"POST", [authority stringByAppendingString:@"/token"], headers,
          [urlForm(fields) dataUsingEncoding:NSUTF8StringEncoding]);
      if (result.status == 200) {
        save(jsonResponse(result), keyGet(key));
        return;
      }
      NSString *error = nil;
      try {
        error = get(json(result.data), @"error");
      } catch (const Error &) {
      }
      if (eq(error, @"authorization_pending"))
        continue;
      if (eq(error, @"slow_down")) {
        interval = std::min(60LL, interval + 5);
        continue;
      }
      NSArray *safe = @[
        @"authorization_declined", @"expired_token", @"bad_verification_code",
        @"invalid_client", @"unauthorized_client"
      ];
      throw Error(
          format(@"Device login stopped: %@",
                 contains(safe, error) ? error : @"authorization failed"),
          @"login-required");
    }
    throw Error(@"Device login expired; start a new login", @"login-required");
  }
  NSString *verifier = randomURL(64), *state = randomURL(32);
  NSData *hash =
      unhex(sha256([verifier dataUsingEncoding:NSASCIIStringEncoding]));
  NSString *challenge = [[[[hash base64EncodedStringWithOptions:0]
      stringByReplacingOccurrencesOfString:@"+"
                                withString:@"-"]
      stringByReplacingOccurrencesOfString:@"/"
                                withString:@"_"]
      stringByReplacingOccurrencesOfString:@"="
                                withString:@""];
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  require(fd >= 0, @"Could not open local login callback", @"login-required");
  @try {
    sockaddr_in address = {};
    address.sin_len = sizeof(address);
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    require(::bind(fd, (sockaddr *)&address, sizeof(address)) == 0 &&
                listen(fd, 4) == 0,
            @"Could not bind local login callback", @"login-required");
    socklen_t size = sizeof(address);
    require(getsockname(fd, (sockaddr *)&address, &size) == 0,
            @"Could not read local callback address", @"login-required");
    NSString *redirect =
        format(@"http://localhost:%d/callback", ntohs(address.sin_port));
    Obj fields = @{
      @"client_id" : config[@"clientId"],
      @"response_type" : @"code",
      @"redirect_uri" : redirect,
      @"scope" : scoped,
      @"state" : state,
      @"code_challenge" : challenge,
      @"code_challenge_method" : @"S256",
      @"response_mode" : @"query",
      @"prompt" : @"select_account"
    };
    browser(format(@"%@/authorize?%@", authority, urlForm(fields)));
    Time deadline = now() + 240;
    NSString *code = nil;
    bool rejected = false;
    while (now() < deadline && !code && !rejected) {
      pollfd p = {fd, POLLIN, 0};
      if (poll(&p, 1, 1000) <= 0)
        continue;
      int client = accept(fd, NULL, NULL);
      if (client < 0)
        continue;
      timeval timeout = {2, 0};
      setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
      char bytes[16384];
      ssize_t n = recv(client, bytes, sizeof(bytes), 0);
      NSString *line =
          n > 0 ? [[NSString alloc] initWithBytes:bytes
                                           length:n
                                         encoding:NSUTF8StringEncoding]
                : nil;
      NSArray *parts = [[line componentsSeparatedByString:@"\r\n"].firstObject
          componentsSeparatedByString:@" "];
      bool good = false;
      if (parts.count >= 2 && eq(parts[0], @"GET")) {
        NSURLComponents *u = [NSURLComponents
            componentsWithString:format(@"http://localhost%@", parts[1])];
        auto q = dict();
        for (NSURLQueryItem *i in u.queryItems) {
          if (!q[i.name])
            q[i.name] = list();
          [q[i.name] addObject:i.value ?: @""];
        }
        if (eq(u.path, @"/callback") && [q[@"state"] count] == 1) {
          NSString *received = q[@"state"][0];
          NSData *a = [received dataUsingEncoding:NSUTF8StringEncoding],
                 *b = [state dataUsingEncoding:NSUTF8StringEncoding];
          unsigned diff = (unsigned)(a.length ^ b.length);
          if (a.length == b.length) {
            const uint8_t *x = (const uint8_t *)a.bytes,
                          *y = (const uint8_t *)b.bytes;
            for (NSUInteger i = 0; i < a.length; i++)
              diff |= x[i] ^ y[i];
          }
          good = diff == 0;
          if (good) {
            if (q[@"error"])
              rejected = true;
            else if ([q[@"code"] count] == 1)
              code = q[@"code"][0];
          }
        }
      }
      const char *reply = good ? "HTTP/1.0 200 OK\r\nContent-Type: text/plain; "
                                 "charset=utf-8\r\nCache-Control: "
                                 "no-store\r\n\r\nReturn to UniBeijingX."
                               : "HTTP/1.0 400 Bad Request\r\nContent-Type: "
                                 "text/plain; charset=utf-8\r\nCache-Control: "
                                 "no-store\r\n\r\nInvalid login callback.";
      send(client, reply, strlen(reply), 0);
      close(client);
    }
    require(code.length && !rejected, @"Graph sign-in cancelled or timed out",
            @"login-required");
    exchange(@{
      @"grant_type" : @"authorization_code",
      @"code" : code,
      @"redirect_uri" : redirect,
      @"code_verifier" : verifier
    },
             keyGet(key));
  } @finally {
    close(fd);
  }
}
} // namespace ubx
