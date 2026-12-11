part of 'lite_server.dart';

/// Where a schema field is read from on an incoming [HttpRequest].
enum FieldSource {
  body,
  query,
  header,
  path;
}

/// Factory creating a fresh [HttpSchema] instance per request.
///
/// Using a factory guarantees per-request isolation under concurrent traffic
/// while letting [LiteServer] instantiate a sample once for introspection.
typedef HttpSchemaFactory<S extends HttpSchema> = S Function();

/// Optional documentation metadata for an [HttpSchema].
///
/// Kept under [HttpSchema.meta] so domain field names such as `description`,
/// `tags`, `summary`, or `hidden` never collide with schema properties.
class HttpSchemaMeta {
  const HttpSchemaMeta({
    this.summary,
    this.description,
    this.tags = const [],
    this.hidden = false,
  });

  final String? summary;
  final String? description;
  final List<String> tags;

  /// Set `true` to exclude this route from generated API documentation.
  final bool hidden;
}

/// Custom validator/normalizer for an [HttpField].
///
/// Return the accepted (optionally transformed) value to pass validation, or
/// `null` to reject the request with `400 Bad Request`.
typedef HttpFieldValidator<T> = T? Function(T value);

/// Typed field descriptor and validated value container for [HttpSchema].
class HttpField<T> {
  HttpField._({
    required this.name,
    required this.source,
    required this.required,
    required this.jsonType,
    this.defaultValue,
    this.description,
    this.minLength,
    this.maxLength,
    this.pattern,
    this.enumValues,
    this.min,
    this.max,
    this.minItems,
    this.maxItems,
    this.item,
    this.objectFields,
    this.allowUnknown = false,
    this.trim = false,
    this.nonBlank = false,
    this.emptyAsNull = false,
    this.validator,
    this.errorMessage,
  }) : _compiledPattern = pattern == null ? null : _compilePattern(pattern);

  static final _patternCache = <String, RegExp>{};

  static RegExp _compilePattern(String pattern) {
    final cached = _patternCache[pattern];
    if (cached != null) {
      return cached;
    }

    final compiled = RegExp(pattern);
    if (_patternCache.length < 256) {
      _patternCache[pattern] = compiled;
    }
    return compiled;
  }

  /// String field descriptor.
  static HttpField<String> string(
    String name, {
    FieldSource source = FieldSource.body,
    bool required = true,
    String? defaultValue,
    int? minLength,
    int? maxLength,
    String? pattern,
    List<String>? enumValues,
    bool trim = false,
    bool nonBlank = false,
    bool emptyAsNull = false,
    HttpFieldValidator<String>? validator,
    String? errorMessage,
    String? description,
  }) =>
      HttpField<String>._(
        name: name,
        source: source,
        required: required,
        jsonType: 'string',
        defaultValue: defaultValue,
        minLength: minLength,
        maxLength: maxLength,
        pattern: pattern,
        enumValues: enumValues,
        trim: trim,
        nonBlank: nonBlank,
        emptyAsNull: emptyAsNull,
        validator: validator,
        errorMessage: errorMessage,
        description: description,
      );

  /// Integer field descriptor.
  static HttpField<int> integer(
    String name, {
    FieldSource source = FieldSource.body,
    bool required = true,
    int? defaultValue,
    num? min,
    num? max,
    bool emptyAsNull = false,
    HttpFieldValidator<int>? validator,
    String? errorMessage,
    String? description,
  }) =>
      HttpField<int>._(
        name: name,
        source: source,
        required: required,
        jsonType: 'integer',
        defaultValue: defaultValue,
        min: min,
        max: max,
        emptyAsNull: emptyAsNull,
        validator: validator,
        errorMessage: errorMessage,
        description: description,
      );

  /// Number (`int` or `double`) field descriptor.
  static HttpField<num> number(
    String name, {
    FieldSource source = FieldSource.body,
    bool required = true,
    num? defaultValue,
    num? min,
    num? max,
    bool emptyAsNull = false,
    HttpFieldValidator<num>? validator,
    String? errorMessage,
    String? description,
  }) =>
      HttpField<num>._(
        name: name,
        source: source,
        required: required,
        jsonType: 'number',
        defaultValue: defaultValue,
        min: min,
        max: max,
        emptyAsNull: emptyAsNull,
        validator: validator,
        errorMessage: errorMessage,
        description: description,
      );

  /// Boolean field descriptor.
  static HttpField<bool> boolean(
    String name, {
    FieldSource source = FieldSource.body,
    bool required = true,
    bool? defaultValue,
    bool emptyAsNull = false,
    HttpFieldValidator<bool>? validator,
    String? errorMessage,
    String? description,
  }) =>
      HttpField<bool>._(
        name: name,
        source: source,
        required: required,
        jsonType: 'boolean',
        defaultValue: defaultValue,
        emptyAsNull: emptyAsNull,
        validator: validator,
        errorMessage: errorMessage,
        description: description,
      );

  /// Typed list field descriptor.
  static HttpField<List<E>> list<E>(
    String name, {
    required HttpField<E> item,
    FieldSource source = FieldSource.body,
    bool required = true,
    List<E>? defaultValue,
    int? minItems,
    int? maxItems,
    HttpFieldValidator<List<E>>? validator,
    String? errorMessage,
    String? description,
  }) =>
      HttpField<List<E>>._(
        name: name,
        source: source,
        required: required,
        jsonType: 'array',
        defaultValue: defaultValue,
        minItems: minItems,
        maxItems: maxItems,
        item: item,
        validator: validator,
        errorMessage: errorMessage,
        description: description,
      );

  /// Nested JSON object field descriptor.
  static HttpField<Map<String, Object?>> object(
    String name, {
    required List<HttpField<Object?>> fields,
    FieldSource source = FieldSource.body,
    bool required = true,
    Map<String, Object?>? defaultValue,
    bool allowUnknown = false,
    HttpFieldValidator<Map<String, Object?>>? validator,
    String? errorMessage,
    String? description,
  }) =>
      HttpField<Map<String, Object?>>._(
        name: name,
        source: source,
        required: required,
        jsonType: 'object',
        defaultValue: defaultValue,
        objectFields: fields,
        allowUnknown: allowUnknown,
        validator: validator,
        errorMessage: errorMessage,
        description: description,
      );

  final String name;
  final FieldSource source;
  final bool required;
  final String jsonType;
  final T? defaultValue;
  final String? description;
  final int? minLength;
  final int? maxLength;
  final String? pattern;
  final List<String>? enumValues;
  final num? min;
  final num? max;
  final int? minItems;
  final int? maxItems;
  final HttpField<Object?>? item;
  final List<HttpField<Object?>>? objectFields;
  final bool allowUnknown;
  final bool trim;
  final bool nonBlank;
  final bool emptyAsNull;
  final HttpFieldValidator<T>? validator;
  final String? errorMessage;

  final RegExp? _compiledPattern;

  bool _hasValue = false;
  T? _value;

  /// Whether the incoming request supplied a value for this field.
  bool get isPresent => _hasValue;

  /// Validated value, falling back to [defaultValue], or `null` when absent.
  T? get valueOrNull => _hasValue ? _value : defaultValue;

  /// Validated non-null value (or [defaultValue]).
  ///
  /// Throws [StateError] when accessed on an omitted optional field without a
  /// default value.
  T get value {
    if (_hasValue) {
      return _value as T;
    }

    if (defaultValue != null) {
      return defaultValue as T;
    }

    throw StateError('Field "$name" was not provided');
  }

  /// Exports this field as an OpenAPI 3.1 / JSON Schema object.
  Map<String, Object?> toJsonSchema() {
    final map = <String, Object?>{'type': jsonType};

    if (description != null) {
      map['description'] = description;
    }
    if (defaultValue != null) {
      map['default'] = defaultValue;
    }
    if (minLength != null) {
      map['minLength'] = minLength;
    }
    if (maxLength != null) {
      map['maxLength'] = maxLength;
    }
    if (pattern != null) {
      map['pattern'] = pattern;
    }
    if (enumValues != null) {
      map['enum'] = enumValues;
    }
    if (min != null) {
      map['minimum'] = min;
    }
    if (max != null) {
      map['maximum'] = max;
    }
    if (minItems != null) {
      map['minItems'] = minItems;
    }
    if (maxItems != null) {
      map['maxItems'] = maxItems;
    }
    if (item != null) {
      map['items'] = item!.toJsonSchema();
    }
    if (objectFields != null) {
      final props = <String, Object?>{};
      final req = <String>[];
      for (final f in objectFields!) {
        props[f.name] = f.toJsonSchema();
        if (f.required && f.defaultValue == null) {
          req.add(f.name);
        }
      }
      map['properties'] = props;
      if (req.isNotEmpty) {
        map['required'] = req;
      }
      map['additionalProperties'] = allowUnknown;
    }

    return map;
  }

  /// Validates [raw] and stores the typed result on this field instance.
  ///
  /// Appends human-readable error strings into [errors] on failure.
  void _validateInto(
    Object? raw,
    List<String> errors, {
    required bool fromString,
    String? pathPrefix,
  }) {
    final label = pathPrefix ?? name;
    final isEmptyString =
        raw is String && (trim ? raw.trim().isEmpty : raw.isEmpty);
    final effectiveRaw =
        emptyAsNull && fromString && isEmptyString ? null : raw;

    if (effectiveRaw == null) {
      if (required && defaultValue == null) {
        _fail(errors, 'Missing required ${source.name} field "$label"');
      }
      return;
    }

    final parsed =
        _parseValue(effectiveRaw, label, errors, fromString: fromString);
    if (parsed == null) {
      return;
    }

    _value = parsed;
    _hasValue = true;
  }

  static const int _maxCollectedErrors = 32;

  void _fail(List<String> errors, String fallback) {
    if (errors.length < _maxCollectedErrors) {
      errors.add(errorMessage ?? fallback);
    }
  }

  T? _parseValue(
    Object raw,
    String label,
    List<String> errors, {
    required bool fromString,
  }) {
    final parsed = _parseBuiltin(raw, label, errors, fromString: fromString);
    if (parsed == null) {
      return null;
    }

    final custom = validator;
    if (custom == null) {
      return parsed;
    }

    final result = custom(parsed);
    if (result == null) {
      _fail(errors, 'Field "$label" failed validation');
      return null;
    }

    return result;
  }

  static String _truncateKey(Object? key) {
    final raw = key.toString();
    return raw.length > 64 ? '${raw.substring(0, 64)}...' : raw;
  }

  bool _checkRange(num value, String label, List<String> errors) {
    if (min != null && value < min!) {
      _fail(errors, 'Field "$label" must be >= $min');
      return false;
    }
    if (max != null && value > max!) {
      _fail(errors, 'Field "$label" must be <= $max');
      return false;
    }
    return true;
  }

  T? _parseBuiltin(
    Object raw,
    String label,
    List<String> errors, {
    required bool fromString,
  }) {
    return switch (jsonType) {
      'string' => _parseString(raw, label, errors),
      'integer' => _parseInt(raw, label, errors, fromString: fromString),
      'number' => _parseNumber(raw, label, errors, fromString: fromString),
      'boolean' => _parseBool(raw, label, errors, fromString: fromString),
      'array' => _parseArray(raw, label, errors, fromString: fromString),
      'object' => _parseObject(raw, label, errors),
      _ => () {
          errors.add('Unsupported field type "$jsonType" on "$label"');
          return null;
        }(),
    };
  }

  T? _parseString(Object raw, String label, List<String> errors) {
    if (raw is! String) {
      _fail(errors, 'Field "$label" must be a string');
      return null;
    }
    final value = trim ? raw.trim() : raw;
    if (nonBlank && value.trim().isEmpty) {
      _fail(errors, 'Field "$label" must not be blank');
      return null;
    }
    if (minLength != null && value.length < minLength!) {
      _fail(errors, 'Field "$label" must be at least $minLength characters');
      return null;
    }
    if (maxLength != null && value.length > maxLength!) {
      _fail(errors, 'Field "$label" must be at most $maxLength characters');
      return null;
    }
    if (_compiledPattern != null && !_compiledPattern.hasMatch(value)) {
      _fail(errors, 'Field "$label" does not match required pattern');
      return null;
    }
    if (enumValues != null && !enumValues!.contains(value)) {
      _fail(errors, 'Field "$label" must be one of: ${enumValues!.join(', ')}');
      return null;
    }
    return value as T;
  }

  T? _parseInt(
    Object raw,
    String label,
    List<String> errors, {
    required bool fromString,
  }) {
    final parsed = raw is int
        ? raw
        : (fromString && raw is String ? int.tryParse(raw) : null);
    if (parsed == null) {
      _fail(errors, 'Field "$label" must be an integer');
      return null;
    }
    return _checkRange(parsed, label, errors) ? parsed as T : null;
  }

  T? _parseNumber(
    Object raw,
    String label,
    List<String> errors, {
    required bool fromString,
  }) {
    final parsed = raw is num
        ? raw
        : (fromString && raw is String ? num.tryParse(raw) : null);
    if (parsed == null || parsed.isNaN || parsed.isInfinite) {
      _fail(errors, 'Field "$label" must be a finite number');
      return null;
    }
    return _checkRange(parsed, label, errors) ? parsed as T : null;
  }

  T? _parseBool(
    Object raw,
    String label,
    List<String> errors, {
    required bool fromString,
  }) {
    bool? parsed;
    if (raw is bool) {
      parsed = raw;
    } else if (fromString && raw is String) {
      final lower = raw.toLowerCase();
      if (lower == 'true' || lower == '1') {
        parsed = true;
      } else if (lower == 'false' || lower == '0') {
        parsed = false;
      }
    }
    if (parsed == null) {
      _fail(errors, 'Field "$label" must be a boolean');
      return null;
    }
    return parsed as T;
  }

  T? _parseArray(
    Object raw,
    String label,
    List<String> errors, {
    required bool fromString,
  }) {
    if (raw is! List) {
      _fail(errors, 'Field "$label" must be a list');
      return null;
    }
    if (minItems != null && raw.length < minItems!) {
      _fail(errors, 'Field "$label" must contain at least $minItems items');
      return null;
    }
    if (maxItems != null && raw.length > maxItems!) {
      _fail(errors, 'Field "$label" must contain at most $maxItems items');
      return null;
    }
    return item!._parseTypedList(
      raw,
      label,
      errors,
      fromString: fromString,
    ) as T?;
  }

  T? _parseObject(Object raw, String label, List<String> errors) {
    if (raw is! Map) {
      _fail(errors, 'Field "$label" must be a JSON object');
      return null;
    }
    final map = <String, Object?>{};
    final known = <String>{};
    final beforeCount = errors.length;

    for (final f in objectFields ?? const <HttpField<Object?>>[]) {
      known.add(f.name);
      final Object? subRaw = raw[f.name];
      if (subRaw == null) {
        if (f.required && f.defaultValue == null) {
          f._fail(errors, 'Missing required field "$label.${f.name}"');
        } else if (f.defaultValue != null) {
          map[f.name] = f.defaultValue;
        }
        continue;
      }
      final val = f._parseValue(
        subRaw,
        '$label.${f.name}',
        errors,
        fromString: false,
      );
      if (val != null) {
        map[f.name] = val;
      }
    }

    if (!allowUnknown) {
      for (final key in raw.keys) {
        if (errors.length >= _maxCollectedErrors) {
          break;
        }
        if (!known.contains(key)) {
          errors.add('Unknown field "$label.${_truncateKey(key)}"');
        }
      }
    } else {
      for (final entry in raw.entries) {
        final key = entry.key.toString();
        if (!known.contains(key)) {
          map[key] = entry.value;
        }
      }
    }

    return errors.length == beforeCount ? map as T : null;
  }

  /// Builds a runtime-typed `List<T>` using this field's own generic type [T].
  List<T>? _parseTypedList(
    List<Object?> rawItems,
    String label,
    List<String> errors, {
    required bool fromString,
  }) {
    final result = <T>[];
    final beforeCount = errors.length;

    for (var i = 0; i < rawItems.length; i++) {
      if (errors.length >= _maxCollectedErrors) {
        break;
      }
      final entry = rawItems[i];
      if (entry == null) {
        _fail(errors, 'Item "$label[$i]" must not be null');
        continue;
      }

      final parsed = _parseValue(
        entry,
        '$label[$i]',
        errors,
        fromString: fromString,
      );
      if (parsed != null) {
        result.add(parsed);
      }
    }

    return errors.length == beforeCount ? result : null;
  }
}

/// Base class for typed per-route request schemas.
///
/// Subclass [HttpSchema], declare [HttpField] members, and list them in
/// [fields]. Pass the constructor tear-off (`MySchema.new`) to `HttpRoute`.
abstract class HttpSchema {
  /// All fields validated and documented by this schema.
  List<HttpField<Object?>> get fields;

  /// When `false` (default), unexpected JSON body keys are rejected with `400`.
  bool get allowUnknownBodyFields => false;

  /// When `true` (default), validation failures return `400` with JSON field
  /// error details. When `false`, returns a bare `400` with an empty body.
  bool get useSchemaError => true;

  /// Optional per-route body byte ceiling overriding
  /// [LiteServer.maxRequestSize] (e.g. `64 * 1024` for small JSON endpoints).
  /// Exceeding it yields `413`.
  int? get maxBodyBytes => null;

  /// Optional OpenAPI documentation metadata kept separate from field names.
  HttpSchemaMeta get meta => const HttpSchemaMeta();

  /// Cross-field validation hook executed after all individual [fields] pass.
  ///
  /// Append messages to [errors] to fail the request with `400 Bad Request`.
  FutureOr<void> validate(List<String> errors) {}

  HttpErrorHandler? _serverErrorHandler;

  /// Sends the validation failure response. Override in a custom [HttpSchema]
  /// subclass to customize status codes, structure, or localization.
  FutureOr<void> onValidationError(
    HttpRequest request,
    List<String> errors,
  ) {
    final handler = _serverErrorHandler;
    if (handler != null) {
      return handler(
        request,
        HttpError(
          HttpStatus.badRequest,
          'Validation failed',
          code: 'VALIDATION_ERROR',
          details: useSchemaError ? errors : const [],
        ),
      );
    }

    if (!useSchemaError) {
      return request.response.badRequest();
    }

    return request.response.json(
      {'error': 'Validation failed', 'details': errors},
      code: HttpStatus.badRequest,
    );
  }

  FutureOr<void> _validate(
    HttpRequest request, {
    Map<String, String> pathParameters = const {},
  }) {
    final errors = <String>[];
    List<HttpField<Object?>>? bodyFields;

    for (final field in fields) {
      switch (field.source) {
        case FieldSource.path:
          field._validateInto(
            pathParameters[field.name],
            errors,
            fromString: true,
          );

        case FieldSource.query:
          final raw = field.jsonType == 'array'
              ? request.uri.queryParametersAll[field.name]
              : request.uri.queryParameters[field.name];
          field._validateInto(raw, errors, fromString: true);

        case FieldSource.header:
          final values = request.headers[field.name];
          if (field.jsonType == 'array') {
            field._validateInto(values, errors, fromString: true);
          } else if (values != null && values.length > 1) {
            field._fail(errors, 'Duplicate header "${field.name}"');
          } else {
            field._validateInto(values?.first, errors, fromString: true);
          }

        case FieldSource.body:
          (bodyFields ??= []).add(field);
      }
    }

    if (bodyFields == null) {
      return _finishValidation(errors);
    }

    return _validateBodyAndFinish(request, bodyFields, errors);
  }

  Future<void> _validateBodyAndFinish(
    HttpRequest request,
    List<HttpField<Object?>> bodyFields,
    List<String> errors,
  ) async {
    final serverLimit = request.maxBodySize;
    final schemaLimit = maxBodyBytes;
    final effectiveLimit = schemaLimit != null && schemaLimit < serverLimit
        ? schemaLimit
        : serverLimit;

    if (request.headers.contentLength > effectiveLimit) {
      throw HttpRequestTooLargeException(effectiveLimit);
    }

    final rawBytes = await request.readBodyAsBytes(maxSize: effectiveLimit);
    Map<String, Object?>? decoded;

    if (rawBytes.isEmpty) {
      decoded = const {};
    } else {
      try {
        final parsed = jsonDecode(utf8.decode(rawBytes));
        if (parsed is Map<String, Object?>) {
          decoded = parsed;
        } else {
          errors.add('Request body must be a JSON object');
        }
      } on FormatException {
        errors.add('Invalid JSON body');
      }
    }

    if (decoded != null) {
      final known = <String>{};
      for (final field in bodyFields) {
        known.add(field.name);
        field._validateInto(
          decoded[field.name],
          errors,
          fromString: false,
        );
      }

      if (!allowUnknownBodyFields) {
        for (final key in decoded.keys) {
          if (errors.length >= HttpField._maxCollectedErrors) {
            break;
          }
          if (!known.contains(key)) {
            errors.add('Unknown body field "${HttpField._truncateKey(key)}"');
          }
        }
      }
    }

    await _finishValidation(errors);
  }

  FutureOr<void> _finishValidation(List<String> errors) {
    if (errors.isEmpty) {
      final result = validate(errors);
      if (result is Future<void>) {
        return result.then((_) {
          if (errors.isNotEmpty) {
            throw HttpValidationException(errors, schema: this);
          }
        });
      }
    }

    if (errors.isNotEmpty) {
      throw HttpValidationException(errors, schema: this);
    }
  }
}

/// Thrown when a request fails [HttpSchema] validation (`400 Bad Request`).
class HttpValidationException extends HttpBadRequestException {
  const HttpValidationException(this.errors, {this.schema})
      : super('Validation failed', code: 'VALIDATION_ERROR', details: errors);

  final List<String> errors;
  final HttpSchema? schema;

  @override
  String toString() => 'HttpValidationException: ${errors.join('; ')}';
}
