import 'package:dox_openapi/dox_openapi.dart';

/// A response that is a file. [ResponseDoc] always writes JSON.
///
/// ponytail: a media type field on [ResponseDoc] in dox_openapi is the
/// better place. Use it when that package has one, and remove this class.
class BinaryResponseDoc extends ResponseDoc {
  const BinaryResponseDoc({super.schema, super.description});

  static const String mediaType = 'application/octet-stream';

  /// [doc], as a [BinaryResponseDoc] when its schema is a file.
  static ResponseDoc of(ResponseDoc doc) {
    Object? schema = doc.schema;
    return schema is Map && schema['format'] == 'binary'
        ? BinaryResponseDoc(schema: schema, description: doc.description)
        : doc;
  }

  @override
  Map<String, dynamic> toJson(SchemaResolver resolver) {
    return <String, dynamic>{
      'description': description,
      'content': <String, dynamic>{
        mediaType: <String, dynamic>{'schema': schema},
      },
    };
  }
}
