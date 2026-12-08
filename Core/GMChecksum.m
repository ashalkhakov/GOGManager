// This is free and unencumbered software released into the public domain.

#import "GMChecksum.h"
#import "GMBase.h"

@implementation GMChunk
@end

@interface GMChecksumReader : NSObject <NSXMLParserDelegate>
@property (nonatomic, strong) GMChecksum *result;
@property (nonatomic, strong) NSMutableArray<GMChunk *> *chunks;
@property (nonatomic, strong, nullable) GMChunk *chunk;
@property (nonatomic, strong) NSMutableString *text;
@property (nonatomic) int64_t count;
@property (nonatomic) int depth;
@property (nonatomic) BOOL ended;  // </file> seen
@property (nonatomic, copy, nullable) NSString *error;
@end

@implementation GMChecksumReader

- (void)fail:(NSString *)why parser:(NSXMLParser *)parser
{
    if (!_error) _error = why;
    [parser abortParsing];
}

- (void)parser:(NSXMLParser *)parser
    didStartElement:(NSString *)element
       namespaceURI:(NSString *)uri
      qualifiedName:(NSString *)qname
         attributes:(NSDictionary<NSString *, NSString *> *)a
{
    _depth++;
    if (_depth == 1) {
        if (![element isEqual:@"file"]) return [self fail:@"not a checksum XML" parser:parser];
        int64_t size = 0, count = 0;
        _result.name = a[@"name"];
        _result.md5 = a[@"md5"];
        _result.timestamp = a[@"timestamp"];
        _result.offered = [a[@"available"] isEqual:@"1"];
        if (!_result.name.length || !GMIsHex32(_result.md5) || !GMParseInt(a[@"total_size"], &size) || size < 0 ||
            !GMParseInt(a[@"chunks"], &count) || count < 0 || count > (size + GMChunkSize - 1) / GMChunkSize + 1) {
            return [self fail:@"malformed checksum XML" parser:parser];
        }
        _result.size = size;
        _count = count;
        return;
    }
    if (_depth != 2 || ![element isEqual:@"chunk"]) return [self fail:@"malformed chunk in checksum XML" parser:parser];
    if ((int64_t)_chunks.count == _count) return [self fail:@"more chunks than the checksum XML says" parser:parser];
    int64_t cid = 0, from = 0, to = 0;
    if (!GMParseInt(a[@"id"], &cid) || cid != (int64_t)_chunks.count || !GMParseInt(a[@"from"], &from) || !GMParseInt(a[@"to"], &to) ||
        ![a[@"method"] isEqual:@"md5"]) {
        return [self fail:@"malformed chunk in checksum XML" parser:parser];
    }
    int64_t next = _chunks.count ? _chunks.lastObject.to + 1 : 0;
    if (from != next || to < from || to >= _result.size) return [self fail:@"chunks in checksum XML don't cover the file" parser:parser];
    _chunk = [[GMChunk alloc] init];
    _chunk.from = from;
    _chunk.to = to;
    _text = [NSMutableString string];
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string
{
    [_text appendString:string];
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)element namespaceURI:(NSString *)uri qualifiedName:(NSString *)qname
{
    _depth--;
    if (_depth == 0) {
        _ended = YES;
        return;
    }
    if (_chunk) {
        NSString *md5 = GMTrim(_text);
        if (!GMIsHex32(md5)) return [self fail:@"malformed chunk in checksum XML" parser:parser];
        _chunk.md5 = md5;
        [_chunks addObject:_chunk];
        _chunk = nil;
    }
}

@end

@implementation GMChecksum

+ (void)prepare
{
    [self checksumWithXML:[@"<file/>" dataUsingEncoding:NSUTF8StringEncoding]];
}

+ (instancetype)checksumWithXML:(NSData *)xml
{
    GMChecksum *r = [[GMChecksum alloc] init];
    r.chunks = @[];
    if (!xml.length) {
        r.error = @"not a checksum XML";
        return r;
    }
    GMChecksumReader *reader = [[GMChecksumReader alloc] init];
    reader.result = r;
    reader.chunks = [NSMutableArray array];
    reader.text = [NSMutableString string];
    NSXMLParser *parser = [[NSXMLParser alloc] initWithData:xml];
    parser.delegate = reader;
    parser.shouldResolveExternalEntities = NO;
    BOOL parsed = [parser parse];
    if (reader.error) {
        r.error = reader.error;
        return r;
    }
    if (!parsed || !reader.ended) {
        r.error = r.name ? @"truncated checksum XML" : @"not a checksum XML";
        return r;
    }
    NSArray<GMChunk *> *chunks = reader.chunks;
    int64_t next = chunks.count ? chunks.lastObject.to + 1 : 0;
    if ((int64_t)chunks.count != reader.count || next != r.size) {
        r.error = @"chunks in checksum XML don't cover the file";
        return r;
    }
    for (NSUInteger i = 0; i < chunks.count; i++) {
        int64_t len = chunks[i].to - chunks[i].from + 1;
        if (i + 1 < chunks.count ? len != GMChunkSize : len > GMChunkSize) {
            r.error = @"unexpected chunk size in checksum XML";
            return r;
        }
    }
    r.chunks = chunks;
    r.valid = YES;
    if (!r.offered) r.error = @"GOG no longer offers this file";
    return r;
}

@end
