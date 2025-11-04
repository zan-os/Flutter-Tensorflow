import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:test_flutter_app/ml/detector_service.dart';
import 'package:test_flutter_app/models/recognition_model.dart';
import 'package:test_flutter_app/painter/detection_painter.dart';

class MyHome extends StatefulWidget {
  const MyHome({super.key});

  @override
  State<MyHome> createState() => _MyHomeState();
}

class _MyHomeState extends State<MyHome> with WidgetsBindingObserver {
  final imagePicker = ImagePicker();

  Detector? _detector;
  StreamSubscription? _subscription;

  List<Recognition>? results;
  String? imagePath;

  Uint8List? imageBytes;

  int imageWidth = 320;
  int imageHeight = 320;

  int? originalImageWidth;
  int? originalImageHeight;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initDetector();
  }

  void _initDetector() async {
    Detector.start().then((instance) {
      setState(() {
        _detector = instance;
        _subscription = instance.resultsStream.stream.listen((values) async {
          // Dapatkan hasil dari background isolate
          final recognitions = values['recognitions'] as List<Recognition>;
          final int origW = values['originalWidth'] as int;
          final int origH = values['originalHeight'] as int;
          // final Uint8List imageBytes = values['image'] as Uint8List?;

          setState(() {
            results = recognitions;
            // this.imageBytes = imageBytes;
            imageWidth = 320;
            imageHeight = 320;
            originalImageWidth = origW;
            originalImageHeight = origH;
          });
        });
      });
    });
  }

  @override
  void dispose() {
    super.dispose();
    _detector?.stop();
    _subscription?.cancel();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('YOLO Object Detection')),
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Expanded(
              child: Center(
                child: (imagePath != null)
                    ? LayoutBuilder(
                        builder: (context, constraints) {
                          final double viewWidth = constraints.maxWidth;
                          final double viewHeight = constraints.maxHeight;

                          final aspectRatio = viewWidth / viewHeight;

                          print(
                            'Original: ${originalImageWidth}x$originalImageHeight',
                          );
                          print('Canvas: ${viewWidth}x$viewHeight');
                          print('Scale: ${originalImageWidth! / 320}');

                          final double imageAspectRatio =
                              originalImageWidth! / originalImageHeight!;
                          final double viewAspectRatio = viewWidth / viewHeight;

                          double renderWidth, renderHeight, offsetX, offsetY;

                          if (imageAspectRatio > viewAspectRatio) {
                            // Gambar lebih lebar → hitam di atas/bawah
                            renderWidth = viewWidth;
                            renderHeight = viewWidth / imageAspectRatio;
                            offsetX = 0;
                            offsetY = (viewHeight - renderHeight) / 2;
                          } else {
                            // Gambar lebih tinggi → hitam di kiri/kanan
                            renderHeight = viewHeight;
                            renderWidth = viewHeight * imageAspectRatio;
                            offsetX = (viewWidth - renderWidth) / 2;
                            offsetY = 0;
                          }

                          return (imageBytes != null)
                              ? Image.memory(imageBytes!)
                              : AspectRatio(
                                  aspectRatio: aspectRatio,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      // Gambar asli
                                      Image.file(
                                        File(imagePath!),
                                        fit: BoxFit.contain,
                                        width: viewWidth,
                                        height: viewHeight,
                                      ),

                                      // Overlay Bounding Box
                                      if (results != null &&
                                          originalImageWidth != null)
                                        CustomPaint(
                                          painter: DetectionPainter(
                                            recognitions: results!,
                                            originalWidth: originalImageWidth!
                                                .toDouble(),
                                            originalHeight: originalImageHeight!
                                                .toDouble(),
                                            renderWidth: renderWidth,
                                            renderHeight: renderHeight,
                                            offsetX: offsetX,
                                            offsetY: offsetY,
                                          ),
                                          child: Container(),
                                        ),
                                    ],
                                  ),
                                );
                        },
                      )
                    : const Center(child: Text('Pilih Gambar untuk Deteksi')),
              ),
            ),

            // Tombol kamera & galeri
            SizedBox(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  if (Platform.isAndroid || Platform.isIOS)
                    IconButton(
                      onPressed: () async {
                        final result = await imagePicker.pickImage(
                          source: ImageSource.camera,
                        );
                        if (result != null) {
                          setState(() {
                            imagePath = result.path;
                          });
                          _detector?.processFrame(result.path);
                        }
                      },
                      icon: const Icon(Icons.camera, size: 64),
                    ),
                  IconButton(
                    onPressed: () async {
                      final result = await imagePicker.pickImage(
                        source: ImageSource.gallery,
                      );
                      if (result != null) {
                        setState(() {
                          imagePath = result.path;
                        });
                        _detector?.processFrame(result.path);
                      }
                    },
                    icon: const Icon(Icons.photo, size: 64),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
