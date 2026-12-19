import 'package:dox_core/dox_core.dart';

import 'body.dto.dart';
import 'custom.dto.dart';
import 'files.dto.dart';
import 'nested.dto.dart';
import 'response.dto.dart';
import 'rules.dto.dart';

/// Every test DTO, like `lib/generated/dtos.g.dart` in an app.
const List<DtoSchema<Object>> testDtos = <DtoSchema<Object>>[
  $CreateUserDto,
  $NullableViewDto,
  $XrayDto,
  $TextRulesDto,
  $ChangeTextDto,
  $NumberRulesDto,
  $ListRulesDto,
  $DateRulesDto,
  $AllTypesDto,
  $SearchUsersDto,
  $StrictInputDto,
  $WithMessagesDto,
  $SignUpKeysDto,
  $CamelKeysDto,
  $UpdateUserDto,
  $AddressDto,
  $OrderItemDto,
  $CreateOrderDto,
  $SignUpDto,
  $AsyncCheckDto,
  $CreatePostDto,
  $ListPostsDto,
  $UploadAvatarDto,
  $OwnJsonDto,
  $ProductViewDto,
  $SecretProductViewDto,
  $MixedViewDto,
  $XRayDto,
  $RunsViewDto,
  $BodyTagDto,
  $BodyAllDto,
  $BodyBlankDto,
  $BodyConfirmedDto,
];
