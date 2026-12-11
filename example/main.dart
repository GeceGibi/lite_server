// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:isolate';

import 'package:lite_server/lite_server.dart';

import 'routes/home.dart';

void main(List<String> arguments) async {
  final liteServer = LiteServer(
    routes: [
      homeRoute,
      HttpRoute.get(
        path: '/health',
        handler: (request, payload) => request.response.json({'ok': true}),
      ),
      HttpRoute.group(
        path: '/api',
        routes: [
          HttpRoute.get(
            path: 'users',
            handler: (request, payload) => request.response.json(<Object>[]),
          ),
        ],
      ),
      HttpRoute.get(
        path: '/user/<id>',
        handler: (request, payload) =>
            request.response.json(payload.pathParameters),
        routes: [
          HttpRoute.get(
            path: '<pack>',
            handler: (request, payload) =>
                request.response.json(payload.pathParameters),
            routes: [
              HttpRoute.get(
                path: '<dept>',
                handler: (request, payload) =>
                    request.response.json(payload.pathParameters),
              ),
            ],
          ),
        ],
      ),
      HttpRoute.post(
        path: '/user/<id>',
        handler: (request, payload) async {
          final body = await request.readBodyAsJson<Map<String, Object?>>();

          await request.response.json({
            'id': payload.parameter('id'),
            'body': body,
          });
        },
      ),
      HttpRoute.post(
        path: '/upload',
        handler: (request, payload) async {
          final received = <String>[];

          await for (final part in request.multipartData()) {
            received.add(
              part.isFile
                  ? '${part.safeFilename} (${part.bytes.length} bytes)'
                  : '${part.name}=${part.text()}',
            );
          }

          await request.response.json(received);
        },
      ),
      HttpStaticRoute(
        path: '/images',
        directoryPath: 'assets/images/',
        listDirectory: true,
        allowedExtensions: {'jpg', 'png', 'gif'},
      ),
      HttpStaticRoute(
        path: '/web',
        directoryPath: 'assets/web/',
        defaultDocument: 'index.html',
      ),
    ],
    maxRequestSize: 5 * 1024 * 1024,
  );

  print(liteServer.registeredPaths.join('\n'));

  for (var i = 0; i < 5; i++) {
    await Isolate.spawn(startServer, liteServer);
  }

  await startServer(liteServer);
}

Future<void> startServer(LiteServer liteServer) async {
  final server = await HttpServer.bind(
    InternetAddress.anyIPv4,
    9080,
    shared: true,
  )
    ..autoCompress = true;

  liteServer.listen(
    server,
    controllers: [
      const SecurityHeadersController(),
      LoggerController(
        level: LogLevel.errors,
        skipPaths: const {'/health'},
      ),
      CorsOriginController(
        allowedMethods: const {'GET', 'HEAD', 'POST', 'OPTIONS'},
        allowedOrigins: const {'https://example.com'},
        allowCredentials: true,
      ),
      CsrfController(
        trustedOrigins: const {'https://example.com'},
      ),
    ],
  );
}
