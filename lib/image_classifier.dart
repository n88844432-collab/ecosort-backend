import 'package:image_picker/image_picker.dart';
import 'package:tflite_v2/tflite_v2.dart';

class ImageClassifier {
  static Future<Map<String, String>?> pickAndClassifyImage() async {
    try {
      final ImagePicker picker = ImagePicker();
      final XFile? image = await picker.pickImage(source: ImageSource.gallery);

      if (image == null) return null;

      var recognitions = await Tflite.runModelOnImage(
        path: image.path,
        numResults: 1,
        threshold: 0.1,
        imageMean: 127.5, // Normalization check
        imageStd: 127.5,
      );

      print("DEBUG: Gallery Result -> $recognitions");

      String label = "Unknown";
      if (recognitions != null && recognitions.isNotEmpty) {
        label = recognitions[0]['label'].toString();
      }

      return {
        "label": label.toUpperCase(),
        "imagePath": image.path,
        "advice": _getUrduAdvice(label),
        "steps": _getUrduSteps(label),
      };
    } catch (e) {
      print("Classification Error: $e");
      return null;
    }
  }

  static String _getUrduAdvice(String label) {
    String l = label.toLowerCase();
    if (l.contains("plastic")) return "یہ پلاسٹک ہے۔ اسے ری سائیکل بن میں ڈالیں۔";
    if (l.contains("paper")) return "یہ کاغذ ہے۔ اسے خشک کچرے والے ڈبے میں رکھیں۔";
    if (l.contains("metal")) return "یہ دھات ہے۔ اسے صاف کر کے الگ رکھیں۔";
    return "اس فضلے کو مناسب کوڑے دان میں ڈالیں۔";
  }

  static String _getUrduSteps(String label) {
    return "1۔ کچرے کو اچھی طرح صاف کریں۔\n2۔ باقی کچرے سے الگ رکھیں۔";
  }
}