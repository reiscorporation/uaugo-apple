#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Motor de rotas dentro do iPhone (27/12): recebe e devolve o mesmo JSON do
/// servidor. Sem internet: só lê os quadros baixados. Use numa fila só.
@interface OfflineActor : NSObject
- (nullable instancetype)initWithConfigPath:(NSString *)path;
- (nullable NSString *)route:(NSString *)request;
@end

NS_ASSUME_NONNULL_END
