// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#import "Source.h"
#import <Security/Security.h>
#include <cmath>
#include <thread>
@interface UBXReadSession
    : NSObject <NSURLSessionDataDelegate, NSURLSessionTaskDelegate>
@property(nonatomic, strong) NSMutableData *body;
@property(nonatomic, strong) NSHTTPURLResponse *response;
@property(nonatomic, strong) NSError *error;
@property(nonatomic) BOOL oversized;
@property(nonatomic, strong) dispatch_semaphore_t completion;
#ifdef UBX_NATIVE_TEST
@property(nonatomic, strong) NSData *testAnchor;
#endif
@end
@implementation UBXReadSession
- (void)URLSession:(NSURLSession *)session
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
      completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition,
                                  NSURLCredential *))completion {
#ifdef UBX_NATIVE_TEST
  if (self.testAnchor && [challenge.protectionSpace.authenticationMethod
                             isEqual:NSURLAuthenticationMethodServerTrust]) {
    SecTrustRef trust = challenge.protectionSpace.serverTrust;
    SecCertificateRef cert =
        SecCertificateCreateWithData(NULL, (__bridge CFDataRef)self.testAnchor);
    if (cert) {
      SecTrustSetAnchorCertificates(trust, (__bridge CFArrayRef)
                                               @[ (__bridge id)cert ]);
      SecTrustSetAnchorCertificatesOnly(trust, true);
      CFRelease(cert);
    }
    if (cert && SecTrustEvaluateWithError(trust, NULL))
      completion(NSURLSessionAuthChallengeUseCredential,
                 [NSURLCredential credentialForTrust:trust]);
    else
      completion(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
    return;
  }
#endif
  completion(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}
- (void)URLSession:(NSURLSession *)session
                          task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completion {
  completion(nil);
}
- (void)URLSession:(NSURLSession *)session
              dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
  self.response = (NSHTTPURLResponse *)response;
  if (response.expectedContentLength >
      static_cast<long long>(ubx::responseLimit)) {
    self.oversized = YES;
    completion(NSURLSessionResponseCancel);
  } else
    completion(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)task
    didReceiveData:(NSData *)data {
  if (self.body.length + data.length > ubx::responseLimit) {
    self.oversized = YES;
    [task cancel];
  } else
    [self.body appendData:data];
}
- (void)URLSession:(NSURLSession *)session
                    task:(NSURLSessionTask *)task
    didCompleteWithError:(NSError *)error {
  self.error = error;
  dispatch_semaphore_signal(self.completion);
}
@end
namespace ubx {
#ifdef UBX_NATIVE_TEST
__strong NSMutableDictionary *testState = nil;
Obj testRPC(Obj message) {
  NSData *d = jsonData(message, false, true);
  fwrite(d.bytes, 1, d.length, stdout);
  fputc('\n', stdout);
  fflush(stdout);
  char *line = nullptr;
  size_t cap = 0;
  ssize_t n = getline(&line, &cap, stdin);
  if (n <= 0) {
    free(line);
    throw Error(@"Test transport closed", @"protocol");
  }
  NSData *input = [NSData dataWithBytes:line length:n];
  free(line);
  Obj reply = json(input);
  if (reply[@"error"])
    throw Error(sget(reply, @"error"), sget(reply, @"code", @"invalid-source"),
                [reply[@"httpStatus"] intValue]);
  return reply;
}
#endif
bool metadata(NSString *k) {
  return [k hasPrefix:@"@odata."] || [k hasSuffix:@"@odata.associationLink"] ||
         [k hasSuffix:@"@odata.navigationLink"] ||
         [k hasSuffix:@"@odata.type"] || [k hasSuffix:@"@odata.id"];
}
bool meaningful(Obj v) {
  if (obj(v)) {
    for (NSString *k in v)
      if (!metadata(k) && meaningful(v[k]))
        return true;
    return false;
  }
  if (arr(v)) {
    for (Obj x in v)
      if (meaningful(x))
        return true;
    return false;
  }
  return truth(v);
}
static bool populated(Obj v) {
  if (obj(v)) {
    for (NSString *k in v)
      if (!metadata(k) && populated(v[k]))
        return true;
    return false;
  }
  if (arr(v)) {
    for (Obj x in v)
      if (populated(x))
        return true;
    return false;
  }
  return !none(v) && !eq(v, @"");
}
void known(Obj r, NSArray *allowed, NSArray *meta) {
  require(obj(r), @"Object detail is not a record");
  for (NSString *k in r)
    if (!contains(allowed, k) && !contains(meta, k) && !metadata(k))
      require(!populated(r[k]), format(@"Unsupported source field: %@", k),
              @"unsupported-field");
}
void required(Obj r, NSArray *fields) {
  require(obj(r), @"Object detail is not a record");
  for (NSString *k in fields)
    require(has(r, k), @"Selected record details were not fetched completely",
            @"incomplete-detail");
}
NSString *anniversary(Obj value) {
  require(str(value) && [value length] >= 10,
          @"Contact anniversary date required");
  NSString *s = value, *date = [s substringToIndex:10];
  try {
    parseISO(date, false);
    if (s.length > 10) {
      NSString *tail = [s substringFromIndex:10];
      NSString *candidate =
          [tail hasPrefix:@"T"] ? s : format(@"%@T00:00:00%@", date, tail);
      parseISO(candidate, false);
    }
  } catch (const Error &) {
    throw Error(@"Invalid contact anniversary date", @"invalid-source");
  }
  day(date);
  return date;
}
NSURLComponents *https(Obj value) {
  require(str(value),
          @"An explicit HTTPS endpoint without URL credentials is required",
          @"endpoint");
  NSURLComponents *u = [NSURLComponents componentsWithString:value];
  require(u && eq(u.scheme, @"https") && u.host.length && !u.user &&
              !u.password && !u.fragment,
          @"An explicit HTTPS endpoint without URL credentials is required",
          @"endpoint");
  return u;
}
NSString *urlQuote(NSString *s) {
  return
      [string(s) stringByAddingPercentEncodingWithAllowedCharacters:
                     [NSCharacterSet characterSetWithCharactersInString:
                                         @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghij"
                                         @"klmnopqrstuvwxyz0123456789-._~"]];
}
NSString *urlForm(Obj values) {
  auto parts = list();
  for (NSString *k in values) {
    NSString *v = str(values[k]) ? values[k] : [values[k] description];
    NSString *key = [urlQuote(k) stringByReplacingOccurrencesOfString:@"%20"
                                                           withString:@"+"];
    NSString *value = [urlQuote(v) stringByReplacingOccurrencesOfString:@"%20"
                                                             withString:@"+"];
    [parts addObject:format(@"%@=%@", key, value)];
  }
  return [parts componentsJoinedByString:@"&"];
}
void delay(double seconds) {
#ifdef UBX_NATIVE_TEST
  if (testState)
    return;
#endif
  require(std::isfinite(seconds) && seconds >= 0 && seconds <= 60,
          @"Invalid retry delay", @"throttled");
  std::this_thread::sleep_for(std::chrono::duration<double>(seconds));
}
static double retryDelay(Obj header, int attempt) {
  if (!truth(header))
    return 1 << attempt;
  NSString *s = string(header);
  char *end;
  double n = strtod(s.UTF8String, &end);
  if (*end) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    f.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss zzz";
    NSDate *d = [f dateFromString:s];
    n = d ? d.timeIntervalSince1970 - now() : (1 << attempt);
  }
  require(std::isfinite(n) && n <= 30,
          @"Service requested a longer retry; run again later", @"throttled");
  return std::max(0.0, n);
}
Response request(NSString *method, NSString *url, NSDictionary *headers,
                 NSData *data, bool retry) {
  https(url);
  for (int attempt = 0; attempt < (retry ? 3 : 1); attempt++) {
    Response r;
#ifdef UBX_NATIVE_TEST
    if (testState && !isTrue(testState[@"realTransport"])) {
      Obj value = testRPC(@{
        @"operation" : @"http",
        @"method" : method,
        @"url" : url,
        @"headers" : headers,
        @"data" : data ? [data base64EncodedStringWithOptions:0] : (Obj)null()
      });
      NSData *body = [[NSData alloc] initWithBase64EncodedString:value[@"data"]
                                                         options:0];
      require(body && body.length <= responseLimit,
              @"Source response exceeds the read limit", @"limit");
      r = { [value[@"status"] intValue], get(value, @"headers", @{}), body };
    } else
#endif
    {
      UBXReadSession *delegate = [UBXReadSession new];
#ifdef UBX_NATIVE_TEST
      if (str(testState[@"testCA"]))
        delegate.testAnchor =
            [[NSData alloc] initWithBase64EncodedString:testState[@"testCA"]
                                                options:0];
#endif
      delegate.body = [NSMutableData data];
      delegate.completion = dispatch_semaphore_create(0);
      NSURLSessionConfiguration *c =
          NSURLSessionConfiguration.ephemeralSessionConfiguration;
      c.timeoutIntervalForRequest = 45;
      c.timeoutIntervalForResource = 50;
      c.HTTPShouldSetCookies = NO;
      NSOperationQueue *q = [NSOperationQueue new];
      q.maxConcurrentOperationCount = 1;
      NSURLSession *session = [NSURLSession sessionWithConfiguration:c
                                                            delegate:delegate
                                                       delegateQueue:q];
      NSMutableURLRequest *request =
          [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
      request.HTTPMethod = method;
      request.allHTTPHeaderFields = headers;
      request.HTTPBody = data;
      NSURLSessionDataTask *task = [session dataTaskWithRequest:request];
      [task resume];
      bool timed =
          dispatch_semaphore_wait(
              delegate.completion,
              dispatch_time(DISPATCH_TIME_NOW, 55 * NSEC_PER_SEC)) != 0;
      if (timed)
        [task cancel];
      [session finishTasksAndInvalidate];
      require(!delegate.oversized, @"Source response exceeds the read limit",
              @"limit");
#ifdef UBX_NATIVE_TEST
      if (testState && (!delegate.response || delegate.error))
        throw Error(format(@"Native TLS diagnostic %@/%ld",
                           delegate.error.domain ?: @"no-response",
                           (long)delegate.error.code),
                    @"network");
#endif
      require(!timed && !delegate.error && delegate.response,
              @"HTTPS request failed; no complete snapshot was produced",
              @"network");
      auto h = dict();
      for (NSString *k in delegate.response.allHeaderFields)
        h[k.lowercaseString] =
            [delegate.response.allHeaderFields[k] description];
      r = {(int)delegate.response.statusCode, h, delegate.body};
    }
    if (!retry || !contains(@[ @429, @500, @502, @503, @504 ], @(r.status)))
      return r;
    require(attempt < 2, @"Service retry limit reached; snapshot is incomplete",
            @"throttled");
    delay(retryDelay(r.headers[@"retry-after"], attempt));
  }
  throw Error(@"Service retry limit reached", @"throttled");
}
Obj jsonResponse(const Response &r) {
  if (r.status != 200)
    throw Error(format(@"Source HTTP status %d", r.status),
                (r.status == 401 || r.status == 403) ? @"login-required"
                                                     : @"http",
                r.status);
  Obj v;
  try {
    v = json(r.data);
  } catch (const Error &) {
    throw Error(@"Source returned invalid JSON", @"protocol");
  }
  require(obj(v) && !v[@"error"], @"Source returned an API error", @"protocol");
  return v;
}
static NSString *curlQuote(NSString *s) {
  require(str(s) && [s rangeOfString:@"\0"].location == NSNotFound,
          @"Invalid curl option");
  s = [[[[s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
      stringByReplacingOccurrencesOfString:@"\""
                                withString:@"\\\""]
      stringByReplacingOccurrencesOfString:@"\n"
                                withString:@"\\n"]
      stringByReplacingOccurrencesOfString:@"\r"
                                withString:@"\\r"];
  return format(@"\"%@\"", s);
}
Response ewsPost(Obj config, Obj credentials, NSData *payload) {
  https(config[@"endpoint"]);
  NSXMLElement *envelope = parseXML(payload);
  NSXMLElement *body = child(envelope, @"Body", soapNS);
  NSArray *ops = children(body);
  require(ops.count == 1, @"Invalid EWS request");
  NSString *operation = [ops[0] localName];
  require(contains(
              @[
                @"GetFolder", @"FindFolder", @"FindItem", @"GetItem",
                @"GetAttachment"
              ],
              operation),
          @"EWS write operations are disabled", @"permission");
  for (int attempt = 0; attempt < 3; attempt++) {
    Response response;
#ifdef UBX_NATIVE_TEST
    if (testState && !isTrue(testState[@"realTransport"])) {
      Obj r = testRPC(@{
        @"operation" : @"ews",
        @"data" : [payload base64EncodedStringWithOptions:0]
      });
      NSData *d = [[NSData alloc] initWithBase64EncodedString:r[@"data"]
                                                      options:0];
      require(d && d.length <= responseLimit, @"EWS response limit", @"limit");
      response = { [r[@"status"] intValue], get(r, @"headers", @{}), d };
    } else
#endif
    {
      NSString *directory = [NSTemporaryDirectory()
          stringByAppendingPathComponent:format(@"ubx-ews-%@",
                                                NSUUID.UUID.UUIDString)];
      require([NSFileManager.defaultManager
                        createDirectoryAtPath:directory
                  withIntermediateDirectories:NO
                                   attributes:@{
                                     NSFilePosixPermissions : @0700
                                   }
                                        error:NULL],
              @"Cannot create private EWS files", @"network");
      @try {
        NSString *out = [directory stringByAppendingPathComponent:@"body"],
                 *head = [directory stringByAppendingPathComponent:@"headers"];
        NSString *xml = [[NSString alloc] initWithData:payload
                                              encoding:NSUTF8StringEncoding];
        require(xml, @"Invalid EWS payload");
        auto options = [NSMutableArray arrayWithArray:@[
          @"silent", @"show-error", @"proto = \"=https\"",
          @"connect-timeout = 15", @"max-time = 60",
          format(@"max-filesize = %zu", responseLimit),
          format(@"url = %@", curlQuote(config[@"endpoint"])),
          @"request = \"POST\"",
          @"header = \"Content-Type: text/xml; charset=utf-8\"",
          @"header = \"Accept: text/xml\"", @"header = \"Expect:\"",
          format(@"header = %@",
                 curlQuote(format(@"SOAPAction: \"%@/%@\"", msgNS, operation))),
          format(@"output = %@", curlQuote(out)),
          format(@"dump-header = %@", curlQuote(head)),
          format(@"data-binary = %@", curlQuote(xml))
        ]];
        NSString *auth = config[@"auth"];
        if (contains(@[ @"basic", @"ntlm" ], auth)) {
          require(truth(config[@"username"]) && truth(credentials[@"password"]),
                  @"EWS credentials are not in Keychain", @"login-required");
          [options addObject:auth];
          [options
              addObject:format(@"user = %@",
                               curlQuote(format(@"%@:%@", config[@"username"],
                                                credentials[@"password"])))];
        } else if (eq(auth, @"kerberos")) {
          [options addObjectsFromArray:@[ @"negotiate", @"user = \":\"" ]];
        } else {
          require(eq(auth, @"oauth") && truth(credentials[@"access_token"]),
                  @"EWS bearer token is not in Keychain", @"login-required");
          NSString *t = string(credentials[@"access_token"]);
          require([t rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet]
                          .location == NSNotFound,
                  @"Invalid bearer token");
          [options addObject:format(@"header = %@",
                                    curlQuote(format(
                                        @"Authorization: Bearer %@", t)))];
        }
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/curl"];
        task.arguments = @[ @"-q", @"--config", @"-" ];
        NSPipe *input = [NSPipe pipe];
        task.standardInput = input;
        task.standardOutput = [NSFileHandle fileHandleWithNullDevice];
        task.standardError = [NSFileHandle fileHandleWithNullDevice];
        require([task launchAndReturnError:NULL], @"EWS HTTPS transport failed",
                @"network");
        NSData *configData =
            [format(@"%@\n", [options componentsJoinedByString:@"\n"])
                dataUsingEncoding:NSUTF8StringEncoding];
        [input.fileHandleForWriting writeData:configData];
        [input.fileHandleForWriting closeFile];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:65];
        while (task.running && deadline.timeIntervalSinceNow > 0)
          [NSThread sleepForTimeInterval:.02];
        if (task.running)
          [task terminate];
        [task waitUntilExit];
        require(task.terminationStatus == 0, @"EWS HTTPS transport failed",
                @"network");
        NSData *d = [NSData dataWithContentsOfFile:out];
        require(d && d.length <= responseLimit, @"EWS response limit",
                @"limit");
        NSString *h =
            [[NSString alloc] initWithContentsOfFile:head
                                            encoding:NSISOLatin1StringEncoding
                                               error:NULL];
        require(h, @"EWS returned no HTTP status", @"protocol");
        h = [h stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
        NSArray *blocks = [h componentsSeparatedByString:@"\n\n"];
        NSString *last = nil;
        for (NSString *b in blocks)
          if ([b hasPrefix:@"HTTP/"])
            last = b;
        require(last, @"EWS returned no HTTP status", @"protocol");
        NSArray *lines = [last componentsSeparatedByString:@"\n"];
        NSArray *status = [lines[0] componentsSeparatedByString:@" "];
        require(status.count >= 2, @"Invalid EWS HTTP status", @"protocol");
        auto headers = dict();
        for (NSUInteger i = 1; i < lines.count; i++) {
          NSRange colon = [lines[i] rangeOfString:@":"];
          if (colon.location != NSNotFound)
            headers[[[lines[i] substringToIndex:colon.location]
                lowercaseString]] = [[lines[i]
                substringFromIndex:colon.location + 1]
                stringByTrimmingCharactersInSet:NSCharacterSet
                                                    .whitespaceCharacterSet];
        }
        response = {[status[1] intValue], headers, d};
      } @finally {
        [NSFileManager.defaultManager removeItemAtPath:directory error:NULL];
      }
    }
    if (!contains(@[ @429, @502, @503, @504 ], @(response.status)))
      return response;
    require(attempt < 2, @"EWS retry limit reached; snapshot is incomplete",
            @"throttled");
    delay(retryDelay(response.headers[@"retry-after"], attempt));
  }
  throw Error(@"EWS retry limit reached", @"throttled");
}
static const char *service = "org.unibeijingx.ncx.online.v1";
static std::pair<NSData *, SecKeychainItemRef> keyFind(NSString *key) {
  NSData *a = [key dataUsingEncoding:NSUTF8StringEncoding];
  UInt32 size = 0;
  void *bytes = nullptr;
  SecKeychainItemRef item = nullptr;
  OSStatus s = SecKeychainFindGenericPassword(
      NULL, (UInt32)strlen(service), service, (UInt32)a.length,
      (const char *)a.bytes, &size, &bytes, &item);
  if (s == errSecItemNotFound)
    return {nil, nullptr};
  require(s == errSecSuccess, format(@"Keychain read failed (%d)", int(s)),
          @"keychain");
  NSData *d = [NSData dataWithBytes:bytes length:size];
  SecKeychainItemFreeContent(NULL, bytes);
  return {d, item};
}
Obj keyGet(NSString *k) {
#ifdef UBX_NATIVE_TEST
  if (testState && !isTrue(testState[@"realKeychain"]))
    return copy(get(testState[@"store"], k));
#endif
  auto found = keyFind(k);
  if (found.second)
    CFRelease(found.second);
  if (!found.first)
    return nil;
  try {
    return json(found.first);
  } catch (const Error &) {
    throw Error(@"Stored online credentials are invalid", @"keychain");
  }
}
void keyPut(NSString *k, Obj value) {
#ifdef UBX_NATIVE_TEST
  if (testState && !isTrue(testState[@"realKeychain"])) {
    if (!testState[@"store"])
      testState[@"store"] = dict();
    testState[@"store"][k] = copy(value);
    return;
  }
#endif
  NSData *d = jsonData(value), *a = [k dataUsingEncoding:NSUTF8StringEncoding];
  auto found = keyFind(k);
  OSStatus status;
  if (found.second) {
    status = SecKeychainItemModifyAttributesAndData(found.second, NULL,
                                                    (UInt32)d.length, d.bytes);
    CFRelease(found.second);
  } else
    status = SecKeychainAddGenericPassword(
        NULL, (UInt32)strlen(service), service, (UInt32)a.length,
        (const char *)a.bytes, (UInt32)d.length, d.bytes, NULL);
  require(status == errSecSuccess,
          format(@"Keychain write failed (%d)", int(status)), @"keychain");
}
void keyDelete(NSString *k) {
#ifdef UBX_NATIVE_TEST
  if (testState && !isTrue(testState[@"realKeychain"])) {
    [testState[@"store"] removeObjectForKey:k];
    return;
  }
#endif
  auto found = keyFind(k);
  if (found.second) {
    OSStatus s = SecKeychainItemDelete(found.second);
    CFRelease(found.second);
    require(s == errSecSuccess, @"Keychain removal failed", @"keychain");
  }
}
} // namespace ubx
