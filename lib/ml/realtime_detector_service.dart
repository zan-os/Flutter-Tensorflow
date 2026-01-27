// Copyright 2023 The Flutter team. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:test_flutter_app/models/recognition_model.dart';
import 'package:test_flutter_app/utils/image_helper.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

enum _Codes { init, busy, ready, detect, result }

/// A command sent between [RealtimeDetector] and [_DetectorServer].
class _Command {
  const _Command(this.code, {this.args});

  final _Codes code;
  final List<Object>? args;
}

/// A Simple Detector that handles object detection via Service
///
/// All the heavy operations like pre-processing, detection, ets,
/// are executed in a background isolate.
/// This class just sends and receives messages to the isolate.
class RealtimeDetector {
  static const String _modelPath = 'assets/yolo11n_int8.tflite';

  RealtimeDetector._(this._isolate, this._interpreter, this._labels);

  final Isolate _isolate;
  late final Interpreter _interpreter;
  late final List<String> _labels;

  // To be used by detector (from UI) to send message to our Service ReceivePort
  late final SendPort _sendPort;

  bool _isReady = false;

  // // Similarly, StreamControllers are stored in a queue so they can be handled
  // // asynchronously and serially.
  final StreamController<Map<String, dynamic>> resultsStream =
      StreamController<Map<String, dynamic>>();

  /// Open the database at [path] and launch the server on a background isolate..
  static Future<RealtimeDetector> start() async {
    final ReceivePort receivePort = ReceivePort();
    // sendPort - To be used by service Isolate to send message to our ReceiverPort
    final Isolate isolate = await Isolate.spawn(
      _DetectorServer._run,
      receivePort.sendPort,
    );

    final RealtimeDetector result = RealtimeDetector._(
      isolate,
      await _loadModel(),
      await _loadLabels(),
    );
    receivePort.listen((message) {
      result._handleCommand(message as _Command);
    });
    return result;
  }

  static Future<Interpreter> _loadModel() async {
    final interpreterOptions = InterpreterOptions();

    if (Platform.isAndroid) {
      try {
        interpreterOptions.addDelegate(GpuDelegateV2());
      } catch (e) {
        interpreterOptions.addDelegate(XNNPackDelegate());
      }
    } else if (Platform.isIOS) {
      interpreterOptions.addDelegate(CoreMlDelegate());
    }

    return Interpreter.fromAsset(
      _modelPath,
      options: interpreterOptions..threads = 4,
    );
  }

  static Future<List<String>> _loadLabels() async {
    // return (await rootBundle.loadString(_labelPath)).split('\n');
    return List.generate(80, (index) => 'cls_$index');
  }

  /// Starts CameraImage processing
  void processFrame(CameraImage imagePath) {
    if (_isReady) {
      _sendPort.send(_Command(_Codes.detect, args: [imagePath]));
    }
  }

  /// Handler invoked when a message is received from the port communicating
  /// with the database server.
  void _handleCommand(_Command command) {
    switch (command.code) {
      case _Codes.init:
        _sendPort = command.args?[0] as SendPort;
        // ----------------------------------------------------------------------
        // Before using platform channels and plugins from background isolates we
        // need to register it with its root isolate. This is achieved by
        // acquiring a [RootIsolateToken] which the background isolate uses to
        // invoke [BackgroundIsolateBinaryMessenger.ensureInitialized].
        // ----------------------------------------------------------------------
        RootIsolateToken rootIsolateToken = RootIsolateToken.instance!;
        _sendPort.send(
          _Command(
            _Codes.init,
            args: [rootIsolateToken, _interpreter.address, _labels],
          ),
        );
      case _Codes.ready:
        _isReady = true;
      case _Codes.busy:
        _isReady = false;
      case _Codes.result:
        _isReady = true;
        resultsStream.add(command.args?[0] as Map<String, dynamic>);
      default:
        debugPrint('Detector unrecognized command: ${command.code}');
    }
  }

  /// Kills the background isolate and its detector server.
  void stop() {
    _isolate.kill();
  }
}

/// The portion of the [RealtimeDetector] that runs on the background isolate.
///
/// This is where we use the new feature Background Isolate Channels, which
/// allows us to use plugins from background isolates.
class _DetectorServer {
  /// Input size of image (height = width = 320)
  static const int mlModelInputSize = 320;

  /// Result confidence threshold
  static const double confidence = 0.5;
  Interpreter? _interpreter;
  List<String>? _labels;

  _DetectorServer(this._sendPort);

  final SendPort _sendPort;

  // ----------------------------------------------------------------------
  // Here the plugin is used from the background isolate.
  // ----------------------------------------------------------------------

  /// The main entrypoint for the background isolate sent to [Isolate.spawn].
  static void _run(SendPort sendPort) {
    ReceivePort receivePort = ReceivePort();
    final _DetectorServer server = _DetectorServer(sendPort);
    receivePort.listen((message) async {
      final _Command command = message as _Command;
      await server._handleCommand(command);
    });
    // receivePort.sendPort - used by UI isolate to send commands to the service receiverPort
    sendPort.send(_Command(_Codes.init, args: [receivePort.sendPort]));
  }

  /// Handle the [command] received from the [ReceivePort].
  Future<void> _handleCommand(_Command command) async {
    switch (command.code) {
      case _Codes.init:
        // ----------------------------------------------------------------------
        // The [RootIsolateToken] is required for
        // [BackgroundIsolateBinaryMessenger.ensureInitialized] and must be
        // obtained on the root isolate and passed into the background isolate via
        // a [SendPort].
        // ----------------------------------------------------------------------
        RootIsolateToken rootIsolateToken =
            command.args?[0] as RootIsolateToken;
        // ----------------------------------------------------------------------
        // [BackgroundIsolateBinaryMessenger.ensureInitialized] for each
        // background isolate that will use plugins. This sets up the
        // [BinaryMessenger] that the Platform Channels will communicate with on
        // the background isolate.
        // ----------------------------------------------------------------------
        BackgroundIsolateBinaryMessenger.ensureInitialized(rootIsolateToken);
        _interpreter = Interpreter.fromAddress(command.args?[1] as int);
        _labels = command.args?[2] as List<String>;
        _sendPort.send(const _Command(_Codes.ready));
      case _Codes.detect:
        _sendPort.send(const _Command(_Codes.busy));
        _convertCameraImage(command.args?[0] as CameraImage);
      default:
        debugPrint('_DetectorService unrecognized command ${command.code}');
    }
  }

  void _convertCameraImage(CameraImage cameraImage) {
    var preConversionTime = DateTime.now().millisecondsSinceEpoch;

    convertCameraImageToImage(cameraImage).then((image) {
      if (image != null) {
        if (Platform.isAndroid) {
          image = img.copyRotate(image, angle: 90);
        }

        final results = analyseImage(image, preConversionTime);
        _sendPort.send(_Command(_Codes.result, args: [results]));
      }
    });
  }

  Map<String, dynamic> analyseImage(img.Image? image, int preConversionTime) {
    var conversionElapsedTime =
        DateTime.now().millisecondsSinceEpoch - preConversionTime;

    var preProcessStart = DateTime.now().millisecondsSinceEpoch;

    /// Pre-process the image
    /// Resizing image for model [320, 320]
    final imageInput = img.copyResize(
      image!,
      width: mlModelInputSize,
      height: mlModelInputSize,
    );

    // Creating matrix representation, [320, 320, 3]
    final input = List.generate(
      1,
      (_) => List.generate(
        mlModelInputSize,
        (_) => List.generate(mlModelInputSize, (_) => List.filled(3, 0.0)),
      ),
    );

    for (int y = 0; y < mlModelInputSize; y++) {
      for (int x = 0; x < mlModelInputSize; x++) {
        final pixel = imageInput.getPixel(x, y);
        input[0][y][x][0] = pixel.r / 255.0;
        input[0][y][x][1] = pixel.g / 255.0;
        input[0][y][x][2] = pixel.b / 255.0;
      }
    }

    var preProcessElapsedTime =
        DateTime.now().millisecondsSinceEpoch - preProcessStart;

    var inferenceTimeStart = DateTime.now().millisecondsSinceEpoch;

    // Jalankan inference tetap sama
    final output = _runInference(input);

    final outputTensor = output[0]; // [300, 6]

    final List<Rect> locations = [];
    final List<int> classes = [];
    final List<double> scores = [];

    for (var i = 0; i < outputTensor.length; i++) {
      final detection = outputTensor[i]; // [6] => [x1, y1, x2, y2, conf, class]

      final xmin = detection[0] * mlModelInputSize;
      final ymin = detection[1] * mlModelInputSize;
      final xmax = detection[2] * mlModelInputSize;
      final ymax = detection[3] * mlModelInputSize;
      double score = detection[4];
      final classIndex = detection[5].toInt();

      if (score > 1) score /= 100.0;

      // Clamp agar tidak keluar dari frame
      final rect = Rect.fromLTRB(
        xmin.clamp(0, mlModelInputSize).toDouble(),
        ymin.clamp(0, mlModelInputSize).toDouble(),
        xmax.clamp(0, mlModelInputSize).toDouble(),
        ymax.clamp(0, mlModelInputSize).toDouble(),
      );

      locations.add(rect);
      classes.add(classIndex);
      scores.add(score);
    }

    // Generate Recognition + Gambar bounding box
    List<Recognition> recognitions = [];
    for (var i = 0; i < locations.length; i++) {
      if (scores[i] > confidence) {
        recognitions.add(
          Recognition(i, _labels![classes[i]], scores[i], locations[i]),
        );

        // // Gambar bounding box (merah)
        // img.drawRect(
        //   imageInput,
        //   x1: locations[i].left.toInt(),
        //   y1: locations[i].top.toInt(),
        //   x2: locations[i].right.toInt(),
        //   y2: locations[i].bottom.toInt(),
        //   color: img.ColorRgb8(255, 0, 0),
        //   thickness: 3,
        // );

        // // Opsional: tambahkan label text di atas box
        // img.drawString(
        //   imageInput,
        //   '${_labels![classes[i]]} ${(scores[i] * 100).toStringAsFixed(1)}%',
        //   font: img.arial14,
        //   color: img.ColorRgb8(255, 255, 255),
        // );
      }
    }

    var inferenceElapsedTime =
        DateTime.now().millisecondsSinceEpoch - inferenceTimeStart;

    var totalElapsedTime =
        DateTime.now().millisecondsSinceEpoch - preConversionTime;

    // Encode image (hasil akhir dengan bounding box)
    final resultImageBytes = Uint8List.fromList(img.encodeJpg(imageInput));

    // Return hasil lengkap
    return {
      "recognitions": recognitions,
      "image": resultImageBytes,
      "originalWidth": image.width,
      "originalHeight": image.height,
      "stats": <String, String>{
        'Conversion time:': conversionElapsedTime.toString(),
        'Pre-processing time:': preProcessElapsedTime.toString(),
        'Inference time:': inferenceElapsedTime.toString(),
        'Total prediction time:': totalElapsedTime.toString(),
        'Frame': '${image.width} X ${image.height}',
      },
    };
  }

  /// Object detection main function
  List<List<List<double>>> _runInference(List<List<List<List<double>>>> input) {
    // Output sesuai shape [1, 300, 6]
    final output = List.generate(
      1,
      (_) => List.generate(300, (_) => List.filled(6, 0.0)),
    );

    _interpreter!.run(input, output);

    return output;
  }
}
