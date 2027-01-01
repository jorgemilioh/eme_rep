import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'version.dart';

/// Lo que llega de un servicio puede ser cualquier cosa: lo que no es lo esperado, se queda vacío.
typedef Json = Map<String, Object?>;

String textOf(Object? v) => v is String ? v.trim() : '';
int intOf(Object? v) => v is num ? v.toInt() : 0;
List<Json> listOf(Object? v) => v is List ? [...v.whereType<Json>()] : const [];
Json mapOf(Object? v) => v is Json ? v : const {};

/// Un servicio que no responde como debe. [message] se enseña tal cual.
class WebException implements Exception {
  const WebException(this.message, {this.body});

  final String message;

  /// Lo que explica el servicio, si dice algo.
  final List<int>? body;

  @override
  String toString() => message;
}

typedef _Answer = (int status, Duration after, List<int> body);

/// Consultas a un servicio gratuito, sin abusar: espaciadas y respetando sus esperas.
class Web {
  Web(
    this.service, {
    required this.gap,
    this.tries = 3,
    this.timeout = const Duration(seconds: 15),
    this.rest = const Duration(seconds: 2),
    this.refusals = const {429, 503},
    this.patience = const Duration(seconds: 6),
    this._contact,
    int burst = 1,
    int lanes = 1,
  }) : _free = lanes,
       _slack = gap * (burst - 1);

  /// Cómo se llama, para los avisos.
  final String service;

  /// Dónde escribir al autor de la app, para los que lo piden.
  final Uri? _contact;

  /// Descanso entre el comienzo de dos consultas, de media: tras un rato sin usarlo se pueden
  /// hacer varias seguidas.
  final Duration gap;
  final Duration _slack;

  /// Cuántas veces se intenta si dice que está ocupado.
  final int tries;
  final Duration timeout;

  /// Lo que se espera si está ocupado y no dice cuánto.
  final Duration rest;

  /// Con qué respuestas dice que está ocupado.
  final Set<int> refusals;

  /// Si lo último que ha dicho es que está ocupado.
  final ValueNotifier<bool> busy = ValueNotifier(false);

  /// Lo que se espera sin decir nada; más, se le dice al usuario.
  final Duration patience;

  late final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    // La identificación que piden estos servicios. Nada del usuario.
    ..userAgent = [
      'Reproductor/$appVersion',
      if (_contact case final c?) '( $c )',
    ].join(' ');

  /// Las que aún pueden empezar sin esperar a que acabe otra.
  int _free;
  final Queue<Completer<void>> _line = Queue();
  DateTime _next = DateTime(0);

  /// Lo que devuelve [url], o `null` si no existe.
  Future<List<int>?> bytes(
    Uri url, {
    int limit = 4 << 20,
    Map<String, String>? form,
  }) => _patiently(() => _ask(url, limit, form));

  /// Si hay algo en [url]. No baja nada ni sigue a donde lleve.
  Future<bool> exists(Uri url) async =>
      await _patiently(() async {
        final request = await _client.getUrl(url)
          ..followRedirects = false;
        final response = await request.close();
        unawaited(response.listen(null, onError: (_) {}).cancel());
        final status = response.isRedirect ? 200 : response.statusCode;
        return (status, _after(response), const <int>[]);
      }) !=
      null;

  /// Con [form] lo envía, en lugar de solo pedir.
  Future<Object?> json(Uri url, {Map<String, String>? form}) async {
    final found = await bytes(url, form: form);
    if (found == null) return null;
    try {
      return jsonDecode(utf8.decode(found, allowMalformed: true));
    } on FormatException {
      throw WebException('$service ha respondido algo que no se entiende');
    }
  }

  Future<List<int>?> _patiently(Future<_Answer> Function() ask) async {
    if (_free > 0) {
      _free--;
    } else {
      final turn = Completer<void>();
      _line.add(turn);
      await turn.future;
    }
    try {
      return await _insist(ask);
    } finally {
      _line.isEmpty ? _free++ : _line.removeFirst().complete();
    }
  }

  Future<List<int>?> _insist(Future<_Answer> Function() ask) async {
    for (var i = 1; ; i++) {
      final now = DateTime.now();
      final wait = _next.subtract(_slack).difference(now);
      if (wait > patience) {
        throw WebException(
          '$service pide esperar ${(wait.inMilliseconds / 1000).ceil()} s',
        );
      }
      // El hueco se reserva antes de esperar: puede haber otras a la vez.
      _next = (_next.isAfter(now) ? _next : now).add(gap);
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      try {
        final (status, after, body) = await ask().timeout(timeout);
        busy.value = refusals.contains(status);
        if (status == 200) return body;
        if (status == 404) return null;
        if (!busy.value) {
          throw WebException('$service ha fallado (error $status)', body: body);
        }
        // Un poco más de lo pedido y al azar, para que no vuelvan todos a la vez.
        final pause = after * (1 + Random().nextDouble() * .3);
        final again = DateTime.now().add(pause + _slack);
        if (again.isAfter(_next)) _next = again;
        if (i == tries) throw WebException('$service está ocupado');
      } on TimeoutException {
        throw WebException('$service no responde');
      } on IOException {
        // Un corte suelto se arregla solo; sin conexión falla enseguida otra vez.
        if (i == 1) continue;
        throw WebException('No hay conexión con $service');
      }
    }
  }

  static const _hops = 5;

  /// Sigue las redirecciones, pero nunca de una dirección cifrada a otra que no lo está.
  Future<HttpClientResponse> _follow(Uri url) async {
    for (var i = 0; i <= _hops; i++) {
      final request = await _client.getUrl(url)
        ..followRedirects = false;
      final response = await request.close();
      if (!response.isRedirect) return response;
      final to = Uri.tryParse(response.headers.value('location') ?? '');
      unawaited(response.listen(null, onError: (_) {}).cancel());
      if (to == null) break;
      final next = url.resolveUri(to);
      if (next.scheme != url.scheme) {
        throw WebException('$service lleva a una dirección que no es segura');
      }
      url = next;
    }
    throw WebException('$service da demasiadas vueltas');
  }

  /// Lo enviado no se repite en otra dirección, así que no sigue redirecciones.
  Future<HttpClientResponse> _send(Uri url, Map<String, String> form) async {
    final request = await _client.postUrl(url)
      ..followRedirects = false
      ..headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
      )
      ..headers.set(HttpHeaders.contentEncodingHeader, 'gzip')
      ..add(gzip.encode(utf8.encode(Uri(queryParameters: form).query)));
    return request.close();
  }

  Future<_Answer> _ask(Uri url, int limit, Map<String, String>? form) async {
    final response = await (form == null ? _follow(url) : _send(url, form));
    final body = <int>[];
    await for (final part in response) {
      body.addAll(part);
      if (body.length > limit) {
        throw WebException('$service ha enviado demasiado');
      }
    }
    return (response.statusCode, _after(response), body);
  }

  Duration _after(HttpClientResponse response) {
    final said = int.tryParse(response.headers.value('retry-after') ?? '');
    return said == null ? rest : Duration(seconds: said.clamp(1, 3600));
  }

  void close() => _client.close(force: true);
}
