// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#pragma once
#import "Date.h"
namespace ubx {
inline void require(bool ok, NSString *message,
                    NSString *code = @"invalid-source") {
  need(ok, message, code);
}
constexpr size_t responseLimit = 8 * 1024 * 1024, itemLimit = 10000,
                 pageLimit = 1000;
bool metadata(NSString *key);
bool meaningful(Obj value);
void known(Obj record, NSArray *allowed, NSArray *meta = @[]);
void required(Obj record, NSArray *fields);
NSString *anniversary(Obj value);
NSURLComponents *https(Obj value);
NSString *urlQuote(NSString *value);
NSString *urlForm(Obj values);
struct Response {
  int status;
  __strong NSDictionary *headers;
  __strong NSData *data;
};
Response request(NSString *method, NSString *url, NSDictionary *headers,
                 NSData *data = nil, bool retry = true);
Response ewsPost(Obj config, Obj credentials, NSData *payload);
Obj jsonResponse(const Response &r);
void delay(double seconds);
Obj keyGet(NSString *key);
void keyPut(NSString *key, Obj value);
void keyDelete(NSString *key);
struct GraphAuth {
  __strong Obj config;
  __strong NSArray *apps;
  __strong NSString *base;
  __strong NSString *authority;
  __strong NSString *key;
  __strong NSArray *scopes;
  GraphAuth(Obj config, NSArray *apps);
  NSString *token(bool force = false);
  void bind(Obj user);
  Obj save(Obj result, Obj previous = nil);
  Obj exchange(Obj fields, Obj previous = nil);
  void login(NSString *notice, bool device);
};
Obj photo(NSData *data);
Obj grayPhoto(NSData *pixels);
struct Fields {
  __strong NSString *app;
  __strong Obj identifier;
  __strong NSMutableArray *report;
  __strong NSMutableDictionary *originals;
  Fields(NSString *a, Obj i, NSMutableArray *r)
      : app(a), identifier(i ?: null()), report(r), originals(dict()) {}
  void changed(NSString *field, NSString *reason,
               NSString *action = @"omitted");
  void failed(NSString *field, const Error &error);
  NSString *clean(Obj value, NSString *field);
  NSString *body(Obj value, Obj kind, NSString *field = @"body");
};
void skip(NSMutableArray *rows, NSString *app, Obj identifier,
          const Error &error);
Obj graphContact(Obj record);
NSArray *graphContactFields();
NSArray *graphEventFields();
NSArray *graphTaskFields();
NSArray *graphUnsupported();
NSArray *graphMeta();
NSDictionary *graphContactDetails();
NSArray *graphNullable(NSString *app);
Obj graphEvent(Obj record);
Obj graphTask(Obj record);
Obj graphProjection(Obj record, NSString *app, NSMutableArray *changes,
                    Obj selection);
Obj finishProjection(Obj record, Obj selection, Fields &fields);
void markIncompleteSeries(Obj record, NSString *path, Obj identifier, Obj originalStart);
Obj normalTime(Obj value, Obj selection, Fields &fields, NSString *field);
Obj preflight(Obj profile, Obj source, NSUInteger recordBytes = 0);
Obj canonical(Obj profile);
Obj validateProfile(Obj profile, bool fetching = true);
struct Graph {
  __strong Obj config;
  __strong NSArray *apps;
  GraphAuth auth;
  size_t pages = 0, items = 0;
  Graph(Obj c, NSArray *a) : config(c), apps(a), auth(c, a) {}
  NSString *url(NSString *path);
  Response getResponse(NSString *path);
  Obj read(NSString *path);
  NSArray *all(NSString *path);
  Obj detail(NSString *app, NSString *path);
  Obj series(NSString *identifier);
  Obj discover();
  Obj fetch(Obj selection);
};
extern NSString *const soapNS, *const msgNS, *const typeNS;
NSArray<NSXMLElement *> *children(NSXMLNode *node);
NSXMLElement *child(NSXMLNode *node, NSString *name, NSString *ns = nil);
NSString *xtext(NSXMLNode *node);
NSString *xstr(NSXMLNode *node, NSString *name, NSString *fallback = nil);
NSString *attr(NSXMLNode *node, NSString *key);
Obj xvalue(NSXMLNode *node);
NSXMLElement *elem(NSXMLElement *parent, NSString *ns, NSString *name,
                   NSString *value = nil, Obj attributes = nil);
NSXMLElement *parseXML(NSData *data);
NSString *xid(NSXMLElement *node);
Obj ewsContact(NSXMLElement *node);
Obj ewsEvent(NSXMLElement *node);
Obj ewsTask(NSXMLElement *node);
Obj ewsProjection(NSXMLElement *node, NSString *app, NSMutableArray *changes,
                  Obj selection);
Obj ewsRecurrence(NSXMLElement *node);
struct EWS {
  __strong Obj config;
  __strong NSArray *apps;
  __strong Obj credentials;
  __strong NSString *version;
  __strong Obj serverVersion;
  size_t pages = 0;
  EWS(Obj c, NSArray *a);
  NSXMLElement *call(NSString *operation,
                     const std::function<void(NSXMLElement *)> &build);
  void folderID(NSXMLElement *parent, NSString *identifier);
  NSXMLElement *shape(NSXMLElement *parent, NSString *name = @"ItemShape",
                      bool full = false);
  Obj folder(NSString *identifier);
  Obj discover();
  NSArray *find(NSString *folder);
  NSXMLElement *detail(NSString *identifier, NSString *app);
  NSData *contactPhoto(NSXMLElement *entry);
  Obj fetch(Obj selection);
};
#ifdef UBX_NATIVE_TEST
extern __strong NSMutableDictionary *testState;
Obj testRPC(Obj message);
Obj sourceTest(Obj input);
#endif
} // namespace ubx

namespace ubx { void memberReport(Obj raw,NSXMLElement* xml,Obj result,NSMutableArray* report); }

namespace ubx { void fitMemberReport(Obj identifier,NSMutableArray* report); }
