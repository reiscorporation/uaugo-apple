#import "OfflineActor.h"

#include <exception>
#include <string>

// Funções do ValhallaWrapper (include/main.h). Declaradas aqui para não puxar
// os cabeçalhos do Valhalla, do Boost e do Protobuf para dentro do app.
class ValhallaMobileHttpClient;
std::string route(const char *request, void *actor);
void *create_valhalla_actor(const char *config_path, ValhallaMobileHttpClient *http_client);
void delete_valhalla_actor(void *actor);

@implementation OfflineActor {
  void *_actor;
}

- (nullable instancetype)initWithConfigPath:(NSString *)path {
  if (self = [super init]) {
    try {
      _actor = create_valhalla_actor(path.UTF8String, nullptr);
    } catch (const std::exception &e) {
      NSLog(@"Motor offline: %s", e.what());
      _actor = nullptr;
    }
    if (_actor == nullptr) return nil;
  }
  return self;
}

- (nullable NSString *)route:(NSString *)request {
  try {
    const std::string r = ::route(request.UTF8String, _actor);
    return [[NSString alloc] initWithBytes:r.data() length:r.size() encoding:NSUTF8StringEncoding];
  } catch (const std::exception &e) {
    NSLog(@"Motor offline: %s", e.what());
    return nil;
  }
}

- (void)dealloc {
  if (_actor != nullptr) delete_valhalla_actor(_actor);
}

@end
