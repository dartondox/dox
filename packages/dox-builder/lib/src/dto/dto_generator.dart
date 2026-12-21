import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:build/build.dart';
import 'package:source_gen/source_gen.dart';

import '../schema/json_schema_reader.dart';
import '../util.dart';
import 'dto_model.dart';
import 'dto_writer.dart';

/// Writes `$<Name>Dto` for each `@Dto` class of a library, into its
/// `.g.dart` part.
class DoxDtoGenerator extends Generator {
  const DoxDtoGenerator({this.reader = const DtoReader()});

  final DtoReader reader;

  @override
  Future<String?> generate(LibraryReader library, BuildStep buildStep) async {
    List<String> parts = <String>[];
    DtoFlagsReader flags = DtoFlagsReader(reader);
    // the DTO flags need a dox_validation with DtoState.allErrors
    Element? state = library.element.firstFragment.scope
        .lookup('DtoState')
        .getter;
    bool runtimeFlags =
        state is ClassElement && state.getGetter('allErrors') != null;
    // writeObject() needs a dox_annotation with JsonObjectWriter and
    // JsonRun
    LibraryFragment scope = library.element.firstFragment;
    bool jsonWriter = seesDtoWriter(scope);
    bool jsonReader = seesBodyReader(scope);
    bool addressReader = seesAddressReader(scope);
    for (ClassElement element in library.classes) {
      if (!reader.isDto(element)) continue;
      DtoClass dto = reader.read(element);
      reader.check(dto);
      JsonSchemaReader types = JsonSchemaReader(
        AstLoader(buildStep.resolver),
        refPrefix: r'#/$defs/',
      );
      await types.of(element.thisType, nullable: false, toJson: false);
      Map<String, dynamic> schema = <String, dynamic>{
        ...?types.components[dto.name],
      };
      Map<String, dynamic> defs = <String, dynamic>{
        for (MapEntry<String, Map<String, dynamic>> entry
            in types.components.entries)
          if (entry.key != dto.name) entry.key: entry.value,
      };
      if (defs.isNotEmpty) schema[r'$defs'] = defs;
      parts.add(
        DtoWriter(
          dto,
          flags,
          schema,
          runtimeFlags: runtimeFlags,
          jsonWriter: jsonWriter,
          jsonReader: jsonReader && flags.readsBytes(dto),
          addressReader: addressReader,
        ).write(flags.of(element)),
      );
    }
    if (parts.isEmpty) return null;
    return '// ignore_for_file: type=lint\n\n${parts.join('\n')}';
  }
}

/// Finds the [DtoFlags] of DTO classes, nested DTOs too. Each class is
/// read once.
class DtoFlagsReader implements DtoFlagsSource {
  DtoFlagsReader(this.reader);

  final DtoReader reader;
  final Map<ClassElement, DtoFlags> _done = <ClassElement, DtoFlags>{};

  static const DtoFlags _none = DtoFlags(
    checks: false,
    checksAsync: false,
    async: false,
  );

  @override
  DtoFlags flagsOf(DtoType type) {
    DartType dart = type.type;
    InterfaceElement? element = dart is InterfaceType ? dart.element : null;
    return element is ClassElement ? of(element) : _none;
  }

  /// The rules of dox_validation that compare with another field of the
  /// input. They need the map of the body.
  static const Set<String> _compareRules = <String>{
    'Same',
    'Confirmed',
    'Different',
    'FieldCompare',
  };

  /// `true` when [dto] can be read from the bytes of a JSON body, with no
  /// map. Any body that is not right is read again as a map, so a nested
  /// DTO must not run a custom rule while it is read. Its constructor can
  /// run two times for a body that is not right.
  bool readsBytes(DtoClass dto) {
    if (!_readsBytes(dto, nested: false)) return false;
    Set<ClassElement> seen = <ClassElement>{};
    List<DtoClass> left = <DtoClass>[dto];
    while (left.isNotEmpty) {
      for (DtoField field in left.removeLast().fields) {
        InterfaceElement? element = switch (field.type.dto?.type) {
          InterfaceType type => type.element,
          _ => null,
        };
        if (element is! ClassElement || !seen.add(element)) continue;
        DtoClass inner = reader.read(element);
        if (!_readsBytes(inner, nested: true) ||
            !seesBodyReader(element.library.firstFragment)) {
          return false;
        }
        left.add(inner);
      }
    }
    return true;
  }

  bool _readsBytes(DtoClass dto, {required bool nested}) {
    for (DtoField field in dto.fields) {
      // these read the input map
      if (field.requiredWhen.isNotEmpty || field.exclude.isNotEmpty) {
        return false;
      }
      DtoType type = field.type;
      while (type.item != null) {
        type = type.item!;
      }
      if (type.kind == DtoKind.file) return false;
      if (type.kind == DtoKind.any && dto.emptyStringsToNull) return false;
      for (DtoRule rule in field.rules) {
        if (!rule.custom) continue;
        // a rule on a nested DTO can use the messages of that DTO
        if (nested || type.kind == DtoKind.dto) return false;
        DartType? ruleType = rule.value.type;
        if (ruleType is! InterfaceType) return false;
        for (InterfaceType one in <InterfaceType>[
          ruleType,
          ...ruleType.allSupertypes,
        ]) {
          if (_compareRules.contains(one.element.displayName)) return false;
        }
      }
    }
    return true;
  }

  /// The flags of [element].
  DtoFlags of(ClassElement element) {
    DtoFlags? known = _done[element];
    if (known != null) return known;
    // a placeholder, so DTOs that point to each other do not loop
    _done[element] = _none;
    DtoClass dto = reader.read(element);
    bool checks = dto.validate != null;
    bool checksAsync = dto.validateIsAsync;
    bool async = false;
    bool requiredWhen = false;
    for (DtoField field in dto.fields) {
      requiredWhen = requiredWhen || field.requiredWhen.isNotEmpty;
      for (DtoRule rule in field.rules) {
        async = async || rule.isAsync;
      }
      DtoType? nested = field.type.dto;
      if (nested == null) continue;
      DtoFlags inner = flagsOf(nested);
      checks = checks || inner.checks;
      checksAsync = checksAsync || inner.checksAsync;
      async = async || inner.async;
      requiredWhen = requiredWhen || inner.requiredWhen;
    }
    DtoFlags flags = DtoFlags(
      checks: checks,
      checksAsync: checksAsync,
      async: async,
      requiredWhen: requiredWhen,
    );
    _done[element] = flags;
    return flags;
  }
}
