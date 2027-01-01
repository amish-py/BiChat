import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bt_chat/services/bit_ai_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async {
          if (call.method == 'getApplicationSupportDirectory') {
            return Directory.systemTemp.path;
          }
          return null;
        },
      );

  final ai = BitAiService.instance;

  group('BitAiService Offline Assistant Tests', () {
    test('Greetings and bot identification', () {
      final res1 = ai.askSync('hi');
      expect(res1.toLowerCase(), contains('hello'));

      final res2 = ai.askSync('who are you');
      expect(res2, contains('BitAi'));

      final res3 = ai.askSync('what can you do');
      expect(res3, contains('Letters'));
      expect(res3, contains('Math'));
    });

    test('Student Letter & Application Generator', () {
      final sick = ai.askSync('generate me a sick leave letter for 2 days');
      expect(sick, contains('Application for Sick Leave'));
      expect(sick, contains('2 days'));
      expect(sick, contains('Respected Sir/Madam'));

      final fee = ai.askSync('application for fee concession');
      expect(fee, contains('Application for Fee Concession'));
      expect(fee, contains('tuition fee'));

      final intern = ai.askSync('write an internship cover letter');
      expect(intern, contains('Internship Application'));
      expect(intern, contains('Cover Letter'));

      final bonafide = ai.askSync('letter for bonafide certificate');
      expect(bonafide, contains('Bonafide Certificate'));
    });

    test('Student Essay Generator', () {
      final essayAi = ai.askSync('write an essay on artificial intelligence');
      expect(essayAi, contains('Essay: Artificial Intelligence'));
      expect(essayAi, contains('Introduction'));
      expect(essayAi, contains('Conclusion'));

      final customEssay = ai.askSync('essay on robotics');
      expect(customEssay, contains('Essay on robotics'));
    });

    test('Math and calculation solver', () {
      final mult = ai.askSync('calculate 45 * 18');
      expect(mult, contains('810'));

      final div = ai.askSync('what is 120 / 4');
      expect(div, contains('30'));

      final percent = ai.askSync('what is 15% of 200');
      expect(percent, contains('30'));

      final sqrt = ai.askSync('sqrt(144)');
      expect(sqrt, contains('12'));
    });

    test('Programming and computer science snippets', () {
      final binarySearch = ai.askSync('binary search in python');
      expect(binarySearch, contains('def binary_search'));
      expect(binarySearch, contains('O(log n)'));

      final oop = ai.askSync('explain the pillars of oop');
      expect(oop, contains('Encapsulation'));
      expect(oop, contains('Abstraction'));
      expect(oop, contains('Inheritance'));
      expect(oop, contains('Polymorphism'));

      final git = ai.askSync('git commands');
      expect(git, contains('git commit'));
    });

    test('Science and physics/biology/chemistry knowledge', () {
      final newton = ai.askSync('newtons laws of motion');
      expect(newton, contains('First Law'));
      expect(newton, contains('Second Law'));
      expect(newton, contains('Third Law'));

      final ohm = ai.askSync('what is ohms law');
      expect(ohm, contains('V = I'));

      final photo = ai.askSync('photosynthesis equation');
      expect(photo, contains('6CO_2'));

      final mito = ai.askSync('mitochondria');
      expect(mito, contains('Powerhouse of the Cell'));
    });

    test('Study tips and productivity methods', () {
      final pomo = ai.askSync('pomodoro technique');
      expect(pomo, contains('25 minutes'));

      final feynman = ai.askSync('feynman technique');
      expect(feynman, contains('Feynman Technique'));
    });

    test('Helpful fallback for unknown prompts', () {
      final fallback = ai.askSync('random query 12345 xyz');
      expect(fallback, contains('Ai is currently facing internal issue'));
    });

    test('Image prompt detection', () {
      expect(ai.isImagePrompt('generate image of a cute cat'), true);
      expect(ai.isImagePrompt('draw a futuristic car'), true);
      expect(ai.isImagePrompt('solve 5 + 5'), false);
    });

    test('Image generation reports that it is unavailable offline', () async {
      final result = await ai.askWithMedia('generate image of a cute cat');

      expect(result.isImage, isFalse);
      expect(result.imageBytes, isNull);
      expect(result.text, contains('not available offline'));
    });

    test('Offline algorithms and hardware queries', () {
      final fib = ai.askSync('fibonacci sequence');
      expect(fib, contains('def fibonacci'));

      final fact = ai.askSync('calculate factorial in python');
      expect(fact, contains('def factorial'));

      final babbage = ai.askSync('who is the father of computer');
      expect(babbage, contains('Charles Babbage'));

      final ramRom = ai.askSync('ram vs rom');
      expect(ramRom, contains('Random Access Memory'));
    });

    test(
      'Async ask() generates a response with the bundled local model',
      () async {
        const prompt = 'In one sentence, explain why leaves are green.';
        final res = await ai.ask(prompt);

        expect(res.length, greaterThan(10));
        expect(res, isNot(ai.askSync(prompt)));
      },
    );
  });
}
