library;

import 'package:build/build.dart';
import 'package:dox_builder/src/container/container_builder.dart';
import 'package:dox_builder/src/describe/describe_builder.dart';
import 'package:dox_builder/src/dox_builder.dart';
import 'package:dox_builder/src/dto/dto_generator.dart';
import 'package:dox_builder/src/dto/dto_registry_builder.dart';
import 'package:dox_builder/src/env_builder.dart';
import 'package:dox_builder/src/job/job_registry_builder.dart';
import 'package:dox_builder/src/openapi/openapi_builder.dart';
import 'package:dox_builder/src/serialize/serialize_generator.dart';
import 'package:source_gen/source_gen.dart';

export 'src/container/container_builder.dart';
export 'src/describe/describe_builder.dart';
export 'src/dto/dto_generator.dart';
export 'src/dto/dto_model.dart';
export 'src/dto/dto_registry_builder.dart';
export 'src/dto/dto_writer.dart';
export 'src/job/job_registry_builder.dart';
export 'src/schema/dto_schema.dart';
export 'src/schema/json_schema_reader.dart';
export 'src/schema/model_schema.dart';
export 'src/serialize/serialize_generator.dart';
export 'src/serialize/serialize_reader.dart';
export 'src/serialize/serializer_writer.dart';

/// Models (`@DoxModel`), DTOs (`@Dto`), env classes (`@DoxEnv`) and the
/// JSON writers of `@Serialize()` classes go into the `.g.dart` part.
Builder buildDoxModel(BuilderOptions options) => SharedPartBuilder(<Generator>[
  DoxModelBuilder(),
  const DoxDtoGenerator(),
  DoxEnvBuilder(),
  const DoxSerializeGenerator(),
], 'dox_model_generator');

/// Writes `lib/generated/dtos.g.dart` with every DTO of the app.
Builder buildDoxDtos(BuilderOptions options) => const DoxDtoRegistryBuilder();

/// Writes `lib/generated/openapi.g.dart` from the routes, controllers and models.
Builder buildDoxOpenApi(BuilderOptions options) => const DoxOpenApiBuilder();

/// Writes `lib/generated/describe.g.json` with every model, for `dox describe`.
Builder buildDoxDescribe(BuilderOptions options) => const DoxDescribeBuilder();

/// Writes `lib/generated/container.g.dart`: the `@Inject()` classes, routers,
/// providers and model binders of the app.
Builder buildDoxContainer(BuilderOptions options) {
  return const DoxContainerBuilder();
}

/// Writes `lib/generated/jobs.g.dart` with every `@Job()` class of the app,
/// for `QueueConfig(jobs: jobRegistry)` of dox_queue.
Builder buildJobRegistry(BuilderOptions options) {
  return const JobRegistryBuilder();
}
