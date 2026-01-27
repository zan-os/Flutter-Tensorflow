import 'dart:async';
import 'dart:developer';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:test_flutter_app/ml/realtime_detector_service.dart';
import 'package:test_flutter_app/models/recognition_model.dart';
import 'package:test_flutter_app/models/screen_params.dart';
import 'package:test_flutter_app/painter/detection_painter.dart';
import 'package:test_flutter_app/screen/widget/stats_widget.dart';

class RealtimeAnalyzeScreen extends StatefulWidget {
  const RealtimeAnalyzeScreen({super.key});

  @override
  State<RealtimeAnalyzeScreen> createState() => _RealtimeAnalyzeScreenState();
}

class _RealtimeAnalyzeScreenState extends State<RealtimeAnalyzeScreen>
    with WidgetsBindingObserver {
  late List<CameraDescription> cameras;

  CameraController? _cameraController;
  CameraController get _controller => _cameraController!;

  RealtimeDetector? _detector;
  StreamSubscription? _subscription;

  List<Recognition>? results;

  Map<String, String>? stats;

  int? originalImageWidth;
  int? originalImageHeight;

  double renderWidth = 0;
  double renderHeight = 0;
  double offsetX = 0;
  double offsetY = 0;

  bool isScalingUpdated = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initStateAsync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    switch (state) {
      case AppLifecycleState.inactive:
        _cameraController?.stopImageStream();
        _detector?.stop();
        _subscription?.cancel();
        break;
      case AppLifecycleState.resumed:
        _initStateAsync();
        break;
      default:
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cameraController?.dispose();
    _detector?.stop();
    _subscription?.cancel();
    super.dispose();
  }

  void _initStateAsync() async {
    // initialize preview and CameraImage stream
    _initializeCamera();
    // Spawn a new isolate
    RealtimeDetector.start().then((instance) {
      setState(() {
        _detector = instance;
        _subscription = instance.resultsStream.stream.listen((values) {
          log(
            "debug ==> ${values['originalWidth']} x ${values['originalHeight']}",
          );
          setState(() {
            results = values['recognitions'];
            // stats = values['stats'];

            originalImageWidth = values['originalWidth'] as int;
            originalImageHeight = values['originalHeight'] as int;
          });

          _updateScaling();
        });
      });
    });
  }

  void _initializeCamera() async {
    cameras = await availableCameras();
    // cameras[0] for back-camera
    _cameraController =
        CameraController(cameras[0], ResolutionPreset.low, enableAudio: false)
          ..initialize().then((_) async {
            await _controller.startImageStream(onLatestImageAvailable);
            setState(() {});

            /// previewSize is size of each image frame captured by controller
            ///
            /// 352x288 on iOS, 240p (320x240) on Android with ResolutionPreset.low
            ScreenParams.previewSize = _controller.value.previewSize!;
          });
  }

  void onLatestImageAvailable(CameraImage cameraImage) async {
    _detector?.processFrame(cameraImage);
  }

  void _updateScaling() {
    if (originalImageWidth == null ||
        _cameraController == null ||
        isScalingUpdated) {
      log('skipping scaling update...');
      return;
    }

    log('updating scaling...');

    final viewSize = MediaQuery.of(context).size;
    final viewWidth = viewSize.width;
    final viewHeight = viewSize.height * 0.7;

    // Aspect ratio
    final imageAspect = originalImageWidth! / originalImageHeight!;
    final viewAspect = viewWidth / viewHeight;

    if (imageAspect > viewAspect) {
      // Gambar lebih lebar → letterbox atas/bawah
      renderWidth = viewWidth;
      renderHeight = viewWidth / imageAspect;
      offsetX = 0;
      offsetY = (viewHeight - renderHeight) / 2;
    } else {
      // Gambar lebih tinggi → letterbox kiri/kanan
      renderHeight = viewHeight;
      renderWidth = viewHeight * imageAspect;
      offsetX = (viewWidth - renderWidth) / 2;
      offsetY = 0;
    }

    isScalingUpdated = true;
  }

  Widget _statsWidget() => (stats != null)
      ? Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            color: Colors.white.withAlpha(150),
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: stats!.entries
                    .map((e) => StatsWidget(e.key, e.value))
                    .toList(),
              ),
            ),
          ),
        )
      : const SizedBox.shrink();

  @override
  Widget build(BuildContext context) {
    // Return empty container while the camera is not initialized
    if (_cameraController == null || !_controller.value.isInitialized) {
      return const SizedBox.shrink();
    }

    var aspect = 1 / _controller.value.aspectRatio;

    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            AspectRatio(aspectRatio: aspect, child: CameraPreview(_controller)),
            // Stats
            _statsWidget(),
            // Bounding boxes
            if (results != null && originalImageWidth != null)
              LayoutBuilder(
                builder: (context, constraints) {
                  return CustomPaint(
                    size: Size(constraints.maxWidth, constraints.maxHeight),
                    painter: DetectionPainter(
                      recognitions: results!,
                      originalWidth: originalImageWidth!.toDouble(),
                      originalHeight: originalImageHeight!.toDouble(),
                      renderWidth: renderWidth,
                      renderHeight: renderHeight,
                      offsetX: offsetX,
                      offsetY: offsetY,
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
