library;

export 'package:dox_annotation/dox_annotation.dart';
export 'package:dox_annotation/provider.dart';
export 'package:dox_cache/dox_cache.dart'
    show
        CacheConfig,
        CacheEncrypter,
        CacheFlags,
        CacheLock,
        CacheManager,
        CacheStore,
        LockTimeoutException,
        RedisOptions,
        RedisQueueFullError,
        RedisTimeoutError;
export 'package:dox_openapi/dox_openapi.dart'
    show
        DocsUi,
        Info,
        OpenApi,
        OpenApiOperation,
        OpenApiRegistry,
        OpenApiRouteBinding,
        OpenApiSecurity,
        ResponseDoc,
        ScalarOptions,
        ScalarTheme,
        SecurityScheme,
        Server;
export 'package:dox_validation/dox_validation.dart' hide ValidationException;

export 'app.dart';

/// cache
export 'cache/cache.dart';
export 'cache/crypt_cache_encrypter.dart';
export 'constants/constants.dart';
export 'env/env.dart';
export 'env/env_reader.dart';

/// Exceptions
export 'exception/bad_request_exception.dart';
export 'exception/error_page.dart';
export 'exception/exception_handler.dart';
export 'exception/http_status_exception.dart';
export 'exception/internal_error_exception.dart';
export 'exception/not_found_exception.dart';
export 'exception/payload_too_large_exception.dart';
export 'exception/query_exception.dart';
export 'exception/token_mismatch_exception.dart';
export 'exception/too_many_requests_exception.dart';
export 'exception/validation_exception.dart';

/// Request
export 'http/after_response.dart';
// the rule for sending error text to the client (APP_ENV development/local)
export 'http/http_response_handler.dart' show showErrors;
export 'http/request/dox_request.dart';
// the body of a request (`req.requestBody`): its kind tells invalid JSON
// from no body at all.
export 'http/request/http_request_body.dart' show BodyKind, RequestBody;
export 'http/request/request_file.dart';

/// Response
export 'http/response/dox_cookie.dart';
export 'http/response/dox_response.dart'
    hide jsonBytesOf, loadResponse, saveResponse, textBytesOf;
export 'http/response/resumable_stream.dart'
    show ServerSentEvent, resumableStream;
export 'http/response/serializer.dart';
export 'http/response/stream_file.dart';

/// interfaces
export 'interfaces/app_config.dart';

// `AppConfig.tls`: the certificate files of an HTTPS server
export 'package:dox_http_native/dox_http_native.dart' show TlsOptions;

export 'interfaces/auth_middleware.dart';
export 'interfaces/core_flags.dart';
export 'interfaces/next_middleware.dart';
export 'interfaces/port_config.dart';
export 'interfaces/response_handler_interface.dart';
export 'interfaces/router.dart';

export 'package:dox_annotation/server.dart';

export 'server/server_binder.dart'
    show BuiltInServer, CustomServer, ServerBinder;
export 'interfaces/terminable_middleware.dart';

/// OpenAPI
export 'openapi/client/client_language.dart';
export 'openapi/openapi_config.dart';
export 'openapi/openapi_document.dart';

/// Tools
export 'ioc/ioc_container.dart';
export 'isolate/isolate_bus.dart';
export 'middleware/batch_requests.dart' hide checkBatches;
export 'middleware/etag.dart';
export 'middleware/health_check.dart';
export 'middleware/idempotent.dart' hide checkIdempotentStores;
export 'middleware/log_middleware.dart';
export 'middleware/method_override.dart';
export 'middleware/priority_lane.dart'
    hide arriveAtLane, checkLanes, joinInLane, refuseMerged, takeSourceSlot;
export 'middleware/rate_limit.dart';
export 'middleware/request_id.dart';
export 'middleware/request_timeout.dart';
export 'middleware/same_request.dart' show RequestUser;
export 'middleware/security_headers.dart';
export 'middleware/server_timing.dart' hide serverTimingOn, timeHandler;
export 'middleware/single_flight.dart' hide checkSingleFlights;
export 'middleware/validate_signature.dart';
export 'middleware/webhook.dart' hide WebhookReceiver, checkWebhooks;

/// Router
export 'router/route.dart';

/// session
export 'session/session.dart';
export 'session/session_config.dart';
export 'session/session_middleware.dart';

/// Validation
export 'validation/request_validator.dart';

/// Utils
export 'utils/aes_encryptor.dart';
export 'utils/crypt.dart';
export 'utils/extensions.dart';
export 'utils/hash.dart';
export 'utils/json.dart' show JSON;
export 'utils/json_block_writer.dart';
export 'utils/json_body_reader.dart';
export 'utils/key_derivation.dart';
export 'utils/logger.dart';
export 'utils/processors.dart' show Processors;
