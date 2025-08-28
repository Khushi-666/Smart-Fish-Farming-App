import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// ThingSpeak API constants
const String thingSpeakApiBaseUrl = 'https://api.thingspeak.com';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Farm Monitoring System',
      theme: ThemeData(
        primarySwatch: Colors.blue,
        scaffoldBackgroundColor: Colors.white,
      ),
      home: const HomePage(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class Farm {
  final String id;
  final String name;
  String thingSpeakChannelId;  // Changed from espId to thingSpeakChannelId
  String readApiKey;  // Added ThingSpeak read API key
  String writeApiKey;  // Added ThingSpeak write API key
  double phValue;
  double tempValue;
  double turbidityValue;
  bool phActuator;
  bool heaterActuator;
  bool coolerActuator;
  bool turbidityActuator;

  Farm({
    required this.id,
    required this.name,
    required this.thingSpeakChannelId,
    required this.readApiKey,
    required this.writeApiKey,
    this.phValue = 7.0,
    this.tempValue = 25.0,
    this.turbidityValue = 5.0,
    this.phActuator = false,
    this.heaterActuator = false,
    this.coolerActuator = false,
    this.turbidityActuator = false,
  });

  // Set safe ranges for each parameter
  static const double minSafePh = 6.5;
  static const double maxSafePh = 8.0;
  static const double minSafeTemp = 22.0;
  static const double maxSafeTemp = 28.0;
  static const double maxSafeTurbidity = 7.0;

  // Check if values are in safe range
  bool isPhSafe() => phValue >= minSafePh && phValue <= maxSafePh;
  bool isTempSafe() => tempValue >= minSafeTemp && tempValue <= maxSafeTemp;
  bool isTurbiditySafe() => turbidityValue <= maxSafeTurbidity;

  // Convert to JSON for storage
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'thingSpeakChannelId': thingSpeakChannelId,
      'readApiKey': readApiKey,
      'writeApiKey': writeApiKey,
      'phValue': phValue,
      'tempValue': tempValue,
      'turbidityValue': turbidityValue,
      'phActuator': phActuator,
      'heaterActuator': heaterActuator,
      'coolerActuator': coolerActuator,
      'turbidityActuator': turbidityActuator,
    };
  }

  // Create farm from JSON
  factory Farm.fromJson(Map<String, dynamic> json) {
    return Farm(
      id: json['id'],
      name: json['name'],
      thingSpeakChannelId: json['thingSpeakChannelId'] ?? json['espId'] ?? '', // Support old data format
      readApiKey: json['readApiKey'] ?? '',
      writeApiKey: json['writeApiKey'] ?? '',
      phValue: json['phValue'],
      tempValue: json['tempValue'],
      turbidityValue: json['turbidityValue'],
      phActuator: json['phActuator'],
      heaterActuator: json['heaterActuator'] ?? json['tempActuator'] ?? false,
      coolerActuator: json['coolerActuator'] ?? false,
      turbidityActuator: json['turbidityActuator'],
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  _HomePageState createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final PageController _pageController = PageController(initialPage: 0);
  int _currentPage = 0;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  
  bool autoMode = true;
  bool notificationSounds = true;
  bool emergencyAlerts = true;

  // List of farms
  List<Farm> farms = [];
  int selectedFarmIndex = 0;
  
  // Timer for data polling
  Timer? _dataTimer;

  // Add these variables for rate limiting
  DateTime? _lastThingSpeakUpdate;
  static const Duration thingSpeakRateLimit = Duration(seconds: 15);
  
  // Method to check if we can send update to ThingSpeak
  bool _canUpdateThingSpeak() {
    if (_lastThingSpeakUpdate == null) return true;
    
    final timeSinceLastUpdate = DateTime.now().difference(_lastThingSpeakUpdate!);
    return timeSinceLastUpdate >= thingSpeakRateLimit;
  }
  
  // Method to calculate wait time until next update
  int _getWaitTimeInSeconds() {
    if (_lastThingSpeakUpdate == null) return 0;
    
    final timeSinceLastUpdate = DateTime.now().difference(_lastThingSpeakUpdate!);
    final waitTime = thingSpeakRateLimit - timeSinceLastUpdate;
    return waitTime.inSeconds > 0 ? waitTime.inSeconds : 0;
  }

  @override
  void initState() {
    super.initState();
    _loadFarms();
    
    // Start polling data from ThingSpeak every 15 seconds (ThingSpeak has rate limits)
    _dataTimer = Timer.periodic(const Duration(seconds: 15), (timer) {
      if (farms.isNotEmpty) {
        _fetchThingSpeakData(farms[selectedFarmIndex]);
        
        // Handle automatic control if enabled
        if (autoMode) {
          _handleAutomaticControl(farms[selectedFarmIndex]);
        }
      }
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    _dataTimer?.cancel();
    super.dispose();
  }

  // Load farms from SharedPreferences
  Future<void> _loadFarms() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final farmsJson = prefs.getStringList('farms') ?? [];
      
      setState(() {
        farms = farmsJson
            .map((json) => Farm.fromJson(jsonDecode(json)))
            .toList();
            
        // Add a default farm if none exists
        if (farms.isEmpty) {
          farms.add(Farm(
            id: '1',
            name: 'Farm 01',
            thingSpeakChannelId: '2966968',  // Example channel ID
            readApiKey: 'VTLIT005YYN4PH74',  // Default read API key
            writeApiKey: '1TEN3Y4W48D81AI0',  // Default write API key
          ));
        }
      });
    } catch (e) {
      // Handle error
      print('Error loading farms: $e');
    }
  }

  // Save farms to SharedPreferences
  Future<void> _saveFarms() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final farmsJson = farms
          .map((farm) => jsonEncode(farm.toJson()))
          .toList();
      
      await prefs.setStringList('farms', farmsJson);
    } catch (e) {
      // Handle error
      print('Error saving farms: $e');
    }
  }

  // Fetch data from ThingSpeak
  Future<void> _fetchThingSpeakData(Farm farm) async {
    try {
      // Fetch the latest data from ThingSpeak channel
      final response = await http.get(
        Uri.parse('$thingSpeakApiBaseUrl/channels/${farm.thingSpeakChannelId}/feeds/last.json?api_key=${farm.readApiKey}'),
      ).timeout(const Duration(seconds: 10));
        if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        
        setState(() {
          // Update sensor values
          farm.phValue = double.tryParse(data['field3'] ?? '7.0') ?? farm.phValue;
          farm.tempValue = double.tryParse(data['field1'] ?? '25.0') ?? farm.tempValue;
          farm.turbidityValue = double.tryParse(data['field2'] ?? '5.0') ?? farm.turbidityValue;
          
          // Only update actuator states if auto mode is on
          if (autoMode) {
            farm.phActuator = data['field7'] == '1';
            farm.heaterActuator = data['field4'] == '1';
            farm.coolerActuator = data['field5'] == '1';
            farm.turbidityActuator = data['field6'] == '1';
          }
        });
        
        _saveFarms();
      } else {
        print('Error fetching data: ${response.statusCode}');
        _simulateData(farm);
      }
    } catch (e) {
      print('Error fetching data: $e');
      _simulateData(farm);
    }
  }
  
  // Simulate data for demonstration purposes
  void _simulateData(Farm farm) {
    setState(() {
      farm.phValue = 6.5 + (DateTime.now().millisecond % 30) / 10;
      farm.tempValue = 23.0 + (DateTime.now().second % 10);
      farm.turbidityValue = 4.0 + (DateTime.now().millisecond % 60) / 10;
    });
  }

  // Send command to ThingSpeak to control actuators
  Future<void> _sendCommandToThingSpeak(Farm farm, String actuator, bool state) async {
    // Check rate limiting
    if (!_canUpdateThingSpeak()) {
      final waitTime = _getWaitTimeInSeconds();
      _showAlert(
        'Please wait $waitTime seconds before sending another command (ThingSpeak rate limit)',
        isWarning: true
      );
      return;
    }

    // Map actuator names to field numbers in ThingSpeak
    Map<String, int> actuatorFields = {
      'ph': 4,
      'heater': 5,
      'cooler': 6,
      'turbidity': 7,
    };
    
    int fieldNumber = actuatorFields[actuator] ?? 0;
    if (fieldNumber == 0) {
      print('Invalid actuator: $actuator');
      return;
    }
    
    try {
      // Send update to ThingSpeak
      final response = await http.get(
        Uri.parse('$thingSpeakApiBaseUrl/update?api_key=${farm.writeApiKey}&field$fieldNumber=${state ? 1 : 0}'),
      ).timeout(const Duration(seconds: 10));
      
      if (response.statusCode == 200) {
        final data = response.body;
        if (data == '0') {
          print('Failed to send command to ThingSpeak');
          _showAlert(
            'Failed to send command to ThingSpeak. If this persists, please verify your API keys.',
            isError: true
          );
        } else {
          print('Command sent successfully: $actuator = ${state ? 1 : 0}');
          _lastThingSpeakUpdate = DateTime.now(); // Update the last update timestamp
          
          // Update local state
          setState(() {
            if (actuator == 'ph') {
              farm.phActuator = state;
            } else if (actuator == 'heater') {
              farm.heaterActuator = state;
            } else if (actuator == 'cooler') {
              farm.coolerActuator = state;
            } else if (actuator == 'turbidity') {
              farm.turbidityActuator = state;
            }
          });
          
          _saveFarms();
        }
      } else {
        print('HTTP error: ${response.statusCode}');
        _showAlert('Failed to send command. HTTP error: ${response.statusCode}', isError: true);
      }
    } catch (e) {
      print('Error sending command: $e');
      _showAlert('Error sending command: Network error', isError: true);
      
      // For demo, we'll still update the UI
      setState(() {
        if (actuator == 'ph') {
          farm.phActuator = state;
        } else if (actuator == 'heater') {
          farm.heaterActuator = state;
        } else if (actuator == 'cooler') {
          farm.coolerActuator = state;
        } else if (actuator == 'turbidity') {
          farm.turbidityActuator = state;
        }
      });
      
      _saveFarms();
    }
  }

  // Handle automatic control based on sensor values
  void _handleAutomaticControl(Farm farm) {
    if (!autoMode) {
      // If auto mode is off, don't make any automatic changes to actuators
      return;
    }

    // Check if we can update ThingSpeak before proceeding
    if (!_canUpdateThingSpeak()) {
      return; // Skip this update cycle if we're rate limited
    }

    // Only proceed with automatic control if auto mode is on
    // Check pH first
    if (!farm.isPhSafe() && !farm.phActuator) {
      _toggleActuator(farm, 'ph', true);
      _showAlert('pH value out of safe range. pH control activated.');
      return; // Exit to allow this change to complete
    } else if (farm.isPhSafe() && farm.phActuator) {
      _toggleActuator(farm, 'ph', false);
      return;
    }
    
    // Check temperature - only if pH is in safe range
    if (farm.tempValue < Farm.minSafeTemp && !farm.heaterActuator) {
      _toggleActuator(farm, 'heater', true);
      _showAlert('Temperature too low. Heater activated.');
      return;
    } else if (farm.tempValue >= Farm.minSafeTemp && farm.heaterActuator) {
      _toggleActuator(farm, 'heater', false);
      return;
    }
    
    // Check if cooler needs to be activated - only if heater is not active
    if (farm.tempValue > Farm.maxSafeTemp && !farm.coolerActuator && !farm.heaterActuator) {
      _toggleActuator(farm, 'cooler', true);
      _showAlert('Temperature too high. Cooler activated.');
      return;
    } else if (farm.tempValue <= Farm.maxSafeTemp && farm.coolerActuator) {
      _toggleActuator(farm, 'cooler', false);
      return;
    }
    
    // Check turbidity - only if temperature and pH are in safe range
    if (!farm.isTurbiditySafe() && !farm.turbidityActuator) {
      _toggleActuator(farm, 'turbidity', true);
      _showAlert('Turbidity too high. Turbidity control activated.');
      return;
    } else if (farm.isTurbiditySafe() && farm.turbidityActuator) {
      _toggleActuator(farm, 'turbidity', false);
      return;
    }
  }

  void _showAlert(String message, {bool isError = false, bool isWarning = false}) {
    if (!emergencyAlerts && isError) return;
    
    // Show snackbar
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red : (isWarning ? Colors.orange : Colors.blue),
        duration: const Duration(seconds: 3),
      ),
    );
    
    // Play sound if enabled
    if (notificationSounds && (isError || isWarning)) {
      // In a real app, you would play a sound here
      // SystemSound.play(SystemSoundType.alert);
    }
  }

  void _toggleActuator(Farm farm, String actuator, bool state) {
    _sendCommandToThingSpeak(farm, actuator, state);
  }

  void _addNewFarm() {
    TextEditingController channelIdController = TextEditingController();
    TextEditingController nameController = TextEditingController();
    TextEditingController readApiKeyController = TextEditingController();
    TextEditingController writeApiKeyController = TextEditingController();
    
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Add New Farm'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: channelIdController,
                  decoration: const InputDecoration(
                    labelText: 'ThingSpeak Channel ID',
                    hintText: 'e.g., 12345',
                  ),
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Farm Name',
                    hintText: 'e.g., Main Fish Tank',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: readApiKeyController,
                  decoration: const InputDecoration(
                    labelText: 'Read API Key',
                    hintText: 'ThingSpeak read API key',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: writeApiKeyController,
                  decoration: const InputDecoration(
                    labelText: 'Write API Key',
                    hintText: 'ThingSpeak write API key',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
              },
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                if (channelIdController.text.isNotEmpty && 
                    nameController.text.isNotEmpty &&
                    readApiKeyController.text.isNotEmpty &&
                    writeApiKeyController.text.isNotEmpty) {
                  setState(() {
                    farms.add(Farm(
                      id: DateTime.now().millisecondsSinceEpoch.toString(),
                      name: nameController.text,
                      thingSpeakChannelId: channelIdController.text,
                      readApiKey: readApiKeyController.text,
                      writeApiKey: writeApiKeyController.text,
                    ));
                  });
                  _saveFarms();
                  Navigator.pop(context);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Please fill all fields'),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              },
              child: const Text('Add'),
            ),
          ],
        );
      },
    );
  }

  void _editFarm(int index) {
    Farm farm = farms[index];
    TextEditingController channelIdController = TextEditingController(text: farm.thingSpeakChannelId);
    TextEditingController nameController = TextEditingController(text: farm.name);
    TextEditingController readApiKeyController = TextEditingController(text: farm.readApiKey);
    TextEditingController writeApiKeyController = TextEditingController(text: farm.writeApiKey);
    
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit Farm'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: channelIdController,
                  decoration: const InputDecoration(
                    labelText: 'ThingSpeak Channel ID',
                  ),
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Farm Name',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: readApiKeyController,
                  decoration: const InputDecoration(
                    labelText: 'Read API Key',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: writeApiKeyController,
                  decoration: const InputDecoration(
                    labelText: 'Write API Key',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
              },
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                if (channelIdController.text.isNotEmpty && 
                    nameController.text.isNotEmpty &&
                    readApiKeyController.text.isNotEmpty &&
                    writeApiKeyController.text.isNotEmpty) {
                  setState(() {
                    farms[index] = Farm(
                      id: farm.id,
                      name: nameController.text,
                      thingSpeakChannelId: channelIdController.text,
                      readApiKey: readApiKeyController.text,
                      writeApiKey: writeApiKeyController.text,
                      phValue: farm.phValue,
                      tempValue: farm.tempValue,
                      turbidityValue: farm.turbidityValue,
                      phActuator: farm.phActuator,
                      heaterActuator: farm.heaterActuator,
                      coolerActuator: farm.coolerActuator,
                      turbidityActuator: farm.turbidityActuator,
                    );
                  });
                  _saveFarms();
                  Navigator.pop(context);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Please fill all fields'),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.green.shade100,
              Colors.blue.shade200,
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              _buildAppBar(),
              Expanded(
                child: PageView(
                  controller: _pageController,
                  onPageChanged: (index) {
                    setState(() {
                      _currentPage = index;
                    });
                  },
                  children: [
                    _buildLiveInsightsPage(),
                    _buildActuatorControlsPage(),
                  ],
                ),
              ),
              _buildPageIndicator(),
            ],
          ),
        ),
      ),
      drawer: _buildDrawer(),
    );
  }

  Widget _buildAppBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            icon: const Icon(Icons.menu, color: Colors.black),
            onPressed: () {
              _scaffoldKey.currentState!.openDrawer();
            },
          ),
          const Text(
            'ThingSpeak Farm Monitoring',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          CircleAvatar(
            backgroundColor: Colors.black,
            radius: 18,
            child: IconButton(
              icon: const Icon(Icons.person, color: Colors.white, size: 20),
              onPressed: () {
                // Profile actions
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveInsightsPage() {
    if (farms.isEmpty) {
      return const Center(
        child: Text('No farms available. Add a farm to start monitoring.'),
      );
    }
    
    Farm currentFarm = farms[selectedFarmIndex];
    
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'YOUR LIVE INSIGHTS',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                currentFarm.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Colors.blue,
                ),
              ),
            ],
          ),
          Text(
            'ThingSpeak Channel: ${currentFarm.thingSpeakChannelId}',
            style: const TextStyle(
              fontSize: 14,
              fontStyle: FontStyle.italic,
            ),
          ),
          const SizedBox(height: 20),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(16.0),
              decoration: BoxDecoration(
                color: Colors.blue.shade100,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildSensorDisplay('pH value', 'N', currentFarm.phValue, 0, 14, 
                      const [Colors.blue, Colors.green, Colors.yellow, Colors.orange],
                      isInSafeRange: currentFarm.isPhSafe()),
                  
                  _buildSensorDisplay('Temperature', 'T', currentFarm.tempValue, 10, 40, 
                      const [Colors.blue, Colors.green, Colors.yellow, Colors.orange],
                      isInSafeRange: currentFarm.isTempSafe()),
                  
                  _buildSensorDisplay('Turbidity', 't', currentFarm.turbidityValue, 0, 10, 
                      const [Colors.blue, Colors.green, Colors.yellow, Colors.orange],
                      showDroplet: true,
                      isInSafeRange: currentFarm.isTurbiditySafe()),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ElevatedButton.icon(
                icon: const Icon(Icons.refresh),
                label: const Text("Refresh"),
                onPressed: () {
                  _fetchThingSpeakData(currentFarm);
                },
              ),
              Icon(Icons.arrow_forward, color: Colors.black),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSensorDisplay(String title, String symbol, double value, double min, double max, 
      List<Color> gradientColors, {bool showDroplet = false, bool isInSafeRange = true}) {
    
    double percentage = (value - min) / (max - min);
    percentage = percentage.clamp(0.0, 1.0);
    
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Row(
                    children: [
                      if (!isInSafeRange)
                        Icon(Icons.warning, color: Colors.red, size: 18),
                      const SizedBox(width: 5),
                      Text(
                        value.toStringAsFixed(1),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: isInSafeRange ? Colors.black : Colors.red,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        symbol,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Stack(
                children: [
                  Container(
                    height: 20,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: gradientColors,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  Positioned(
                    left: percentage * MediaQuery.of(context).size.width * 0.7,
                    top: 0,
                    bottom: 0,
                    child: Container(
                      width: 2,
                      color: Colors.black,
                    ),
                  ),
                  if (showDroplet)
                    Positioned(
                      left: percentage * MediaQuery.of(context).size.width * 0.7 - 10,
                      top: 18,
                      child: Icon(
                        Icons.water_drop,
                        color: Colors.red,
                        size: 22,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildActuatorControlsPage() {
    if (farms.isEmpty) {
      return const Center(
        child: Text('No farms available. Add a farm to control actuators.'),
      );
    }
    
    Farm currentFarm = farms[selectedFarmIndex];
    
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'YOUR ACTUATOR CONTROLS',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                currentFarm.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Colors.blue,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            autoMode ? 'AutoMode: ON (Controls managed automatically)' : 'AutoMode: OFF (Manual control)',
            style: TextStyle(
              fontSize: 14,
              fontStyle: FontStyle.italic,
              color: autoMode ? Colors.green : Colors.black54,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(16.0),
              decoration: BoxDecoration(
                color: Colors.blue.shade100,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _buildActuatorControl('pH', currentFarm.phActuator, (value) {
                        if (!autoMode) {
                          _toggleActuator(currentFarm, 'ph', value);
                        } else {
                          _showAutoModeAlert();
                        }
                      }),
                      
                      _buildActuatorControl('Heater', currentFarm.heaterActuator, (value) {
                        if (!autoMode) {
                          _toggleActuator(currentFarm, 'heater', value);
                        } else {
                          _showAutoModeAlert();
                        }
                      }),
                    ],
                  ),
                  
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _buildActuatorControl('Cooler', currentFarm.coolerActuator, (value) {
                        if (!autoMode) {
                          _toggleActuator(currentFarm, 'cooler', value);
                        } else {
                          _showAutoModeAlert();
                        }
                      }),
                      
                      _buildActuatorControl('Turbidity', currentFarm.turbidityActuator, (value) {
                        if (!autoMode) {
                          _toggleActuator(currentFarm, 'turbidity', value);
                        } else {
                          _showAutoModeAlert();
                        }
                      }),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 30),
          Row(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              Icon(Icons.arrow_back, color: Colors.black),
            ],
          ),
        ],
      ),
    );
  }

  void _showAutoModeAlert() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Cannot manually control actuators in AutoMode. Turn off AutoMode in settings.'),
        backgroundColor: Colors.orange,
      ),
    );
  }

  Widget _buildActuatorControl(String title, bool isOn, Function(bool) onChanged) {
    return Column(
      children: [
        GestureDetector(
          onTap: () => onChanged(!isOn),
          child: Container(
            width: 100,
            height: 100,
            decoration: BoxDecoration(
              color: isOn ? Colors.green : Colors.red,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                isOn ? 'On' : 'Off',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  Widget _buildPageIndicator() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _buildIndicator(0),
          const SizedBox(width: 8),
          _buildIndicator(1),
        ],
      ),
    );
  }

  Widget _buildIndicator(int index) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _currentPage == index ? Colors.black : Colors.grey,
      ),
    );
  }

  Widget _buildDrawer() {
    return Drawer(
      backgroundColor: Colors.transparent,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.green.shade100,
              Colors.blue.shade200,
            ],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'AutoMatic',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.arrow_back),
                          onPressed: () {
                            Navigator.pop(context);
                          },
                        ),
                        Switch(
                          value: autoMode,
                          onChanged: (value) {
                            setState(() {
                              autoMode = value;
                            });
                          },
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 30),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Farms',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: _addNewFarm,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.builder(
                    itemCount: farms.length,
                    itemBuilder: (context, index) {
                      return Column(
                        children: [
                          ListTile(
                            leading: Icon(
                              Icons.arrow_right,
                              color: selectedFarmIndex == index ? Colors.blue : Colors.black,
                            ),
                            title: Text(
                              farms[index].name,
                              style: TextStyle(
                                fontWeight: selectedFarmIndex == index ? FontWeight.bold : FontWeight.normal,
                                color: selectedFarmIndex == index ? Colors.blue : Colors.black,
                              ),
                            ),
                            subtitle: Text('ESP ID: ${farms[index].thingSpeakChannelId}'),
                            onTap: () {
                              setState(() {
                                selectedFarmIndex = index;
                              });
                              Navigator.pop(context);
                            },
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () {
                                setState(() {
                                  farms.removeAt(index);
                                  if (selectedFarmIndex >= farms.length) {
                                    selectedFarmIndex = farms.isEmpty ? 0 : farms.length - 1;
                                  }
                                });
                                _saveFarms();
                              },
                            ),
                          ),
                          Divider(),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Notification Sounds',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Switch(
                      value: notificationSounds,
                      onChanged: (value) {
                        setState(() {
                          notificationSounds = value;
                        });
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Emergency Alerts',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Switch(
                      value: emergencyAlerts,
                      onChanged: (value) {
                        setState(() {
                          emergencyAlerts = value;
                        });
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text(
                  'User Guide',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}