import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:camera/camera.dart';
import 'package:tflite_v2/tflite_v2.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'login_screen.dart'; // Login Screen file ko link kiya hai

late List<CameraDescription> cameras;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
    ),
  );

  try {
    cameras = await availableCameras();
  } catch (e) {
    debugPrint("❌ Camera setup blocked: $e");
  }
  runApp(const EcoSortApp());
}

class EcoSortApp extends StatelessWidget {
  const EcoSortApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'EcoSort AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        fontFamily: 'Roboto',
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1B5E20),
          primary: const Color(0xFF2E7D32),
          secondary: const Color(0xFF4CAF50),
          surface: const Color(0xFFF7F9F7),
        ),
      ),
      home: const LoginScreen(), // App direct login screen se start hogi
    );
  }
}

// ==================== MAIN NAVIGATION HOLDER ====================
class MainNavigationHolder extends StatefulWidget {
  const MainNavigationHolder({super.key});

  @override
  State<MainNavigationHolder> createState() => _MainNavigationHolderState();
}

class _MainNavigationHolderState extends State<MainNavigationHolder> {
  int _currentIndex = 0;

  final List<Widget> _screens = [
    const EcoSortHome(),
    const SmartTrashMap(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: _screens,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (int index) {
          setState(() {
            _currentIndex = index;
          });
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.qr_code_scanner_rounded),
            selectedIcon: Icon(Icons.qr_code_scanner_rounded, color: Color(0xFF1B5E20)),
            label: 'AI Scanner',
          ),
          NavigationDestination(
            icon: Icon(Icons.pin_drop_rounded),
            selectedIcon: Icon(Icons.pin_drop_rounded, color: Color(0xFF1B5E20)),
            label: 'Recycle Hubs',
          ),
        ],
      ),
    );
  }
}

// ==================== SCREEN 1: AI SCANNER WORKSPACE ====================
class EcoSortHome extends StatefulWidget {
  const EcoSortHome({super.key});

  @override
  State<EcoSortHome> createState() => _EcoSortHomeState();
}

class _EcoSortHomeState extends State<EcoSortHome> {
  CameraController? _cameraController;
  final ImagePicker _picker = ImagePicker();

  bool _isModelLoading = false;
  bool _isDetecting = false;
  String _resultLabel = "READY TO SCAN";
  double _confidence = 0.0;
  File? _selectedImage;
  DateTime? _lastInferenceTime;
  DateTime? _lastIncrementTime;

  int _totalCardboardScanned = 0;
  int _totalPaperScanned = 0;

  String _disposalInstruction = "Point camera towards paper or cardboard waste.";
  String _targetBin = "SCANNING...";
  Color _binColor = Colors.grey;
  IconData _binIcon = Icons.sensors_rounded;

  @override
  void initState() {
    super.initState();
    _initializeSystem();
  }

  Future<void> _initializeSystem() async {
    await _loadAnalyticsData();
    await _loadTFliteModel();
    _initializeLiveCamera();
  }

  Future<void> _loadAnalyticsData() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _totalCardboardScanned = prefs.getInt('cardboard_count') ?? 0;
      _totalPaperScanned = prefs.getInt('paper_count') ?? 0;
    });
  }

  Future<void> _incrementTrashCount(String type) async {
    final now = DateTime.now();
    if (_lastIncrementTime != null && now.difference(_lastIncrementTime!).inSeconds < 3) {
      return;
    }
    _lastIncrementTime = now;

    final prefs = await SharedPreferences.getInstance();
    setState(() {
      if (type == "cardboard") {
        _totalCardboardScanned++;
        prefs.setInt('cardboard_count', _totalCardboardScanned);
      } else if (type == "paper") {
        _totalPaperScanned++;
        prefs.setInt('paper_count', _totalPaperScanned);
      }
    });
  }

  Future<void> _clearAnalyticsLogs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('cardboard_count');
    await prefs.remove('paper_count');
    setState(() {
      _totalCardboardScanned = 0;
      _totalPaperScanned = 0;
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Eco-Analytics History Reset Successfully!")),
      );
    }
  }

  Future<void> _loadTFliteModel() async {
    setState(() => _isModelLoading = true);
    try {
      String? res = await Tflite.loadModel(
        model: "assets/ecosort_paper_advanced.tflite",
        labels: "assets/labels.txt",
      );
      debugPrint("🤖 AI Core Engine Synchronized: $res");
    } catch (e) {
      debugPrint("❌ Model tracking exception: $e");
    } finally {
      setState(() => _isModelLoading = false);
    }
  }

  void _initializeLiveCamera() {
    if (cameras.isEmpty) return;

    _cameraController = CameraController(
      cameras[0],
      ResolutionPreset.medium,
      enableAudio: false,
    );

    _cameraController!.initialize().then((_) {
      if (!mounted) return;

      _cameraController!.startImageStream((CameraImage image) {
        if (_isDetecting || _selectedImage != null) return;

        final now = DateTime.now();
        if (_lastInferenceTime != null && now.difference(_lastInferenceTime!).inMilliseconds < 350) {
          return;
        }
        _lastInferenceTime = now;

        _isDetecting = true;
        _processLiveFrame(image);
      });
      setState(() {});
    }).catchError((e) {
      debugPrint("❌ Live stream failure: $e");
    });
  }

  Future<void> _processLiveFrame(CameraImage img) async {
    try {
      var recognitions = await Tflite.runModelOnFrame(
        bytesList: img.planes.map((plane) => plane.bytes).toList(),
        imageHeight: img.height,
        imageWidth: img.width,
        imageMean: 127.5,
        imageStd: 127.5,
        rotation: 90,
        numResults: 1,
        threshold: 0.3,
      );

      if (recognitions != null && recognitions.isNotEmpty) {
        _updateClassificationResult(
          recognitions[0]['label'].toString(),
          recognitions[0]['confidence'] * 100,
        );
      }
    } catch (e) {
      debugPrint("Stream inference failed: $e");
    } finally {
      _isDetecting = false;
    }
  }

  Future<void> _processGalleryImage(File image) async {
    try {
      var recognitions = await Tflite.runModelOnImage(
        path: image.path,
        numResults: 1,
        threshold: 0.1,
        imageMean: 127.5,
        imageStd: 127.5,
      );

      if (recognitions != null && recognitions.isNotEmpty) {
        _updateClassificationResult(
          recognitions[0]['label'].toString(),
          recognitions[0]['confidence'] * 100,
        );
      } else {
        setState(() {
          _resultLabel = "UNKNOWN MATERIAL";
          _confidence = 0.0;
          _targetBin = "UNKNOWN";
          _disposalInstruction = "Object type unclear. Please re-scan clearly.";
          _binColor = Colors.redAccent;
        });
      }
    } catch (e) {
      debugPrint("Static image analysis failed: $e");
    }
  }

  void _updateClassificationResult(String label, double confidenceScore) {
    if (!mounted) return;
    setState(() {
      _confidence = confidenceScore;
      String cleanLabel = label.toLowerCase().trim();

      if (confidenceScore >= 82.0) {
        _resultLabel = cleanLabel.toUpperCase();

        if (cleanLabel == "cardboard") {
          _targetBin = "BLUE BIN (CORRUGATED)";
          _disposalInstruction = "High grade recyclable! Flatten the box completely to optimize bin space.";
          _binColor = const Color(0xFF0D47A1);
          _binIcon = Icons.inventory_2_rounded;
          _incrementTrashCount("cardboard");
        } else {
          _targetBin = "GREEN BIN (PURE PAPER)";
          _disposalInstruction = "Standard office paper/sheets detected. Ensure it is dry and free of oil.";
          _binColor = const Color(0xFF1B5E20);
          _binIcon = Icons.description_rounded;
          _incrementTrashCount("paper");
        }
      }
      else if (confidenceScore >= 45.0 && confidenceScore < 82.0 && cleanLabel == "paper") {
        _resultLabel = "SOFT / CRUMPLED PAPER";
        _targetBin = "YELLOW BIN (MIXED FIBER)";
        _disposalInstruction = "Structural profile matches Tissue Paper or Old Newspaper. Drop in fiber recycling.";
        _binColor = const Color(0xFFFBC02D);
        _binIcon = Icons.auto_awesome_motion_rounded;
        _incrementTrashCount("paper");
      }
      else {
        _resultLabel = "ANALYZING MATERIAL...";
        _targetBin = "COMPUTING...";
        _disposalInstruction = "Keep object steady under stable light conditions.";
        _binColor = Colors.grey;
        _binIcon = Icons.hourglass_empty_rounded;
      }
    });
  }

  Future<void> _pickGalleryImage() async {
    if (_cameraController != null && _cameraController!.value.isStreamingImages) {
      await _cameraController!.stopImageStream();
    }

    try {
      final XFile? pickedFile = await _picker.pickImage(source: ImageSource.gallery);
      if (pickedFile != null) {
        setState(() {
          _selectedImage = File(pickedFile.path);
          _resultLabel = "COMPUTING DATA...";
        });
        await _processGalleryImage(_selectedImage!);
      } else if (_selectedImage == null) {
        _initializeLiveCamera();
      }
    } catch (e) {
      debugPrint("Media source binding error: $e");
    }
  }

  void _resetToLiveMode() {
    setState(() {
      _selectedImage = null;
      _resultLabel = "READY TO SCAN";
      _confidence = 0.0;
      _targetBin = "SCANNING...";
      _disposalInstruction = "Point camera towards paper or cardboard waste.";
      _binColor = Colors.grey;
      _binIcon = Icons.sensors_rounded;
    });
    _initializeLiveCamera();
  }

  Map<String, dynamic> _getEcoBadge(int total) {
    if (total == 0) return {"name": "Eco Novice", "icon": Icons.eco_outlined, "color": Colors.blueGrey};
    if (total < 15) return {"name": "Nature Ally", "icon": Icons.spa_rounded, "color": Colors.teal};
    if (total < 50) return {"name": "Green Warrior", "icon": Icons.local_activity_rounded, "color": Colors.orangeAccent};
    return {"name": "Recycling King", "icon": Icons.workspace_premium_rounded, "color": const Color(0xFFD4AF37)};
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    Tflite.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    int totalItems = _totalPaperScanned + _totalCardboardScanned;
    var currentBadge = _getEcoBadge(totalItems);

    double waterSaved = totalItems * 0.4;
    double carbonReduced = totalItems * 0.15;

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: AppBar(
        elevation: 4,
        shadowColor: Colors.black12,
        title: const Text(
            "EcoSort AI Scanner",
            style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.5, fontSize: 22)
        ),
        centerTitle: true,
        backgroundColor: theme.colorScheme.primary,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.cleaning_services_rounded, size: 22),
            onPressed: _clearAnalyticsLogs,
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            color: theme.colorScheme.primary.withAlpha(20),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.description_rounded, color: Color(0xFF1B5E20), size: 28),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text("Total Paper", style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey)),
                                Text("$_totalPaperScanned Items", style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.black87)),
                              ],
                            )
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.inventory_2_rounded, color: Color(0xFF0D47A1), size: 28),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text("Total Cardboard", style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey)),
                                Text("$_totalCardboardScanned Items", style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.black87)),
                              ],
                            )
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(color: Colors.blue[50], borderRadius: BorderRadius.circular(10)),
                        child: Row(
                          children: [
                            Icon(Icons.water_drop_rounded, size: 14, color: Colors.blue[700]),
                            const SizedBox(width: 4),
                            Text(
                              "Water Saved: ${waterSaved.toStringAsFixed(1)} Gal",
                              style: TextStyle(fontSize: 11, color: Colors.blue[900], fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(color: Colors.green[50], borderRadius: BorderRadius.circular(10)),
                        child: Row(
                          children: [
                            Icon(Icons.co2_rounded, size: 18, color: Colors.green[700]),
                            const SizedBox(width: 4),
                            Text(
                              "CO2 Reduced: ${carbonReduced.toStringAsFixed(2)} kg",
                              style: TextStyle(fontSize: 11, color: Colors.green[900], fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(color: currentBadge["color"].withAlpha(40), borderRadius: BorderRadius.circular(10)),
                        child: Row(
                          children: [
                            Icon(currentBadge["icon"], size: 14, color: currentBadge["color"]),
                            const SizedBox(width: 4),
                            Text(
                              currentBadge["name"],
                              style: TextStyle(fontSize: 11, color: currentBadge["color"], fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
              child: Card(
                elevation: 10,
                shadowColor: Colors.black38,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                clipBehavior: Clip.antiAlias,
                child: Container(
                  color: Colors.black,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      _selectedImage != null
                          ? Image.file(_selectedImage!, fit: BoxFit.contain, width: double.infinity, height: double.infinity)
                          : (_cameraController != null && _cameraController!.value.isInitialized
                          ? CameraPreview(_cameraController!)
                          : const Center(child: CircularProgressIndicator(color: Colors.green))),
                      if (_isModelLoading)
                        Container(
                          color: const Color(0xBD000000),
                          child: const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(color: Colors.white, strokeWidth: 5),
                                SizedBox(height: 20),
                                Text("Syncing AI Core...", style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 1))
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Container(
              width: double.infinity,
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.only(topLeft: Radius.circular(32), topRight: Radius.circular(32)),
                boxShadow: [
                  BoxShadow(color: Colors.black12, blurRadius: 25, spreadRadius: 5),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 50,
                      height: 5,
                      decoration: BoxDecoration(color: Colors.grey[300], borderRadius: BorderRadius.circular(10)),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          decoration: BoxDecoration(
                            color: _binColor.withAlpha(38),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: _binColor, width: 1.5),
                          ),
                          child: Row(
                            children: [
                              Icon(_binIcon, color: _binColor, size: 20),
                              const SizedBox(width: 8),
                              Text(
                                _resultLabel,
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: _binColor, letterSpacing: 0.5),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Card(
                      elevation: 1,
                      color: Colors.grey[50],
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      child: Padding(
                        padding: const EdgeInsets.all(14.0),
                        child: Row(
                          children: [
                            CircleAvatar(
                              backgroundColor: _binColor,
                              radius: 24,
                              child: const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 26),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text("ASSIGNED ALLOCATION:", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey[500], letterSpacing: 0.5)),
                                  const SizedBox(height: 2),
                                  Text(_targetBin, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: _binColor)),
                                ],
                              ),
                            )
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        _disposalInstruction,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.grey[600], height: 1.4),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text("Confidence Vector", style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.grey)),
                            Text("${_confidence.toStringAsFixed(1)}%", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: _binColor)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: LinearProgressIndicator(
                            value: _confidence / 100,
                            minHeight: 12,
                            backgroundColor: Colors.grey[100],
                            color: _binColor,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              side: BorderSide(color: theme.colorScheme.primary, width: 2),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            ),
                            onPressed: _resetToLiveMode,
                            icon: const Icon(Icons.videocam_rounded, size: 22),
                            label: const Text("LIVE AR SCAN", style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              backgroundColor: theme.colorScheme.primary,
                              foregroundColor: Colors.white,
                              elevation: 3,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            ),
                            onPressed: _pickGalleryImage,
                            icon: const Icon(Icons.collections_rounded, size: 20),
                            label: const Text("GALLERY TEST", style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          )
        ],
      ),
    );
  }
}

// ==================== SCREEN 2: CLEAN RECYCLING HUBS WORKSPACE ====================
class SmartTrashMap extends StatefulWidget {
  const SmartTrashMap({super.key});

  @override
  State<SmartTrashMap> createState() => _SmartTrashMapState();
}

class _SmartTrashMapState extends State<SmartTrashMap> {
  String _selectedHubName = "EcoSort Center Alpha";
  String _selectedHubDetails = "Accepts: Cardboard Boxes, Duplex Sheets & Cartons\nTiming: 09:00 AM - 06:00 PM\nStatus: Active Now";
  int _selectedCardIndex = 0;

  final List<Map<String, dynamic>> _mockHubsList = [
    {
      "id": 0,
      "name": "EcoSort Center Alpha",
      "distance": "0.4 km away",
      "address": "Block H-3, Johar Town, Lahore",
      "details": "Accepts: Cardboard Boxes, Duplex Sheets & Cartons\nTiming: 09:00 AM - 06:00 PM\nStatus: Active Now",
    },
    {
      "id": 1,
      "name": "Lahore Green Fiber Hub",
      "distance": "1.2 km away",
      "address": "Main Boulevard, Gulberg III, Lahore",
      "details": "Accepts: Office Papers, Magazines & Old Newspapers\nTiming: 24/7 Smart Drop Bin Box\nStatus: Open 24 Hours",
    },
    {
      "id": 2,
      "name": "DHA Solid Waste Recycle Station",
      "distance": "3.5 km away",
      "address": "Phase 5 Sector Park, DHA, Lahore",
      "details": "Accepts: All Mixed Paper Products, Shredded Fibers\nTiming: 08:00 AM - 08:00 PM\nStatus: Active Now",
    }
  ];

  void _selectHub(int index) {
    setState(() {
      _selectedCardIndex = index;
      _selectedHubName = _mockHubsList[index]["name"];
      _selectedHubDetails = _mockHubsList[index]["details"];
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F7F4),
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(left: 4.0, bottom: 8.0),
              child: Text(
                "Available Green Hubs",
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.black54),
              ),
            ),
            SizedBox(
              height: 100,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: _mockHubsList.length,
                itemBuilder: (context, index) {
                  bool isSelected = _selectedCardIndex == index;
                  return GestureDetector(
                    onTap: () => _selectHub(index),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      width: 250,
                      margin: const EdgeInsets.only(right: 12, bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isSelected ? const Color(0xFFE8F5E9) : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelected ? const Color(0xFF2E7D32) : Colors.grey[300]!,
                          width: 2,
                        ),
                        boxShadow: const [
                          BoxShadow(color: Colors.black12, blurRadius: 4, offset: Offset(0, 2))
                        ],
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: isSelected ? const Color(0xFF2E7D32) : Colors.grey[200],
                            child: Icon(
                              Icons.pin_drop_rounded,
                              color: isSelected ? Colors.white : const Color(0xFF2E7D32),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _mockHubsList[index]["name"],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _mockHubsList[index]["distance"],
                                  style: const TextStyle(fontSize: 11, color: Colors.grey, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: Card(
                elevation: 4,
                color: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                child: Padding(
                  padding: const EdgeInsets.all(18.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.location_city_rounded, color: Color(0xFF2E7D32), size: 28),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _selectedHubName,
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF1B5E20)),
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 24),
                      Text(
                        "STATION DATA & SCHEDULING:",
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey[500], letterSpacing: 0.5),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _selectedHubDetails,
                        style: const TextStyle(fontSize: 14, height: 1.6, fontWeight: FontWeight.w500, color: Colors.black87),
                      ),
                      const Spacer(),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: () {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text("Routing Map to $_selectedHubName...")),
                            );
                          },
                          icon: const Icon(Icons.navigation_rounded, color: Colors.white),
                          label: const Text("START NAVIGATION", style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2E7D32),
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      )
                    ],
                  ),
                ),
              ),
            )
          ],
        ),
      ),
    );
  }
}