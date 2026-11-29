import 'dart:convert';
import 'package:universal_io/io.dart';
import 'package:another_brother_native/brother_printer.dart';
import 'package:test/test.dart';

void main() {
  group('4.1 Hardware Model Identification Test Vectors (All 6 Families)', () {
    test('PT Series Model Detection & 8-bit Unsigned Addition Wrap (MD-PT-01..05)', () {
      // MD-PT-01: 0x30 ('0'), 0x66 ('f') -> 0x66 + 0x9A = 0x100 == 0 (mod 256) -> Index 0 -> ID 23 (PT-E550W)
      expect(ModelRegistry.detectModel(0x30, 0x66), equals(23));
      expect(ModelRegistry.convertToString(23), equals('PT-E550W'));

      // MD-PT-02: 0x30 ('0'), 0x68 ('h') -> Index 2 -> ID 24 (PT-P750W)
      expect(ModelRegistry.detectModel(0x30, 0x68), equals(24));
      expect(ModelRegistry.convertToString(24), equals('PT-P750W'));

      // MD-PT-03: 0x30 ('0'), 0x7C ('|') -> Last element (Index 22) -> ID 74 (PT-D610BT)
      expect(ModelRegistry.detectModel(0x30, 0x7C), equals(74));
      expect(ModelRegistry.convertToString(74), equals('PT-D610BT'));

      // MD-PT-04: 0x30 ('0'), 0x60 ('`') -> 0x60 + 0x9A = 250 >= 23 -> Fallback 85 (UNSUPPORTED)
      expect(ModelRegistry.detectModel(0x30, 0x60), equals(85));
      expect(ModelRegistry.convertToString(85), equals('UNSUPPORTED'));

      // MD-PT-05: 0x30 ('0'), 0x7D ('}') -> Boundary test: (0x7D + 0x9A) & 0xFF = 23 !< 23 -> Fallback 85
      expect(ModelRegistry.detectModel(0x30, 0x7D), equals(85));
    });

    test('MW Series Model Detection & Unsigned Subtraction Underflow (MD-MW-01..03)', () {
      // MD-MW-01: 0x32 ('2'), 0x33 ('3') -> Index 0 -> ID 0 (MW-140BT)
      expect(ModelRegistry.detectModel(0x32, 0x33), equals(0));
      expect(ModelRegistry.convertToString(0), equals('MW-140BT'));

      // MD-MW-02: 0x32 ('2'), 0x39 ('9') -> Max Index 6 -> ID 67 (MW-270)
      expect(ModelRegistry.detectModel(0x32, 0x39), equals(67));
      expect(ModelRegistry.convertToString(67), equals('MW-270'));

      // MD-MW-03: 0x32 ('2'), 0x32 ('2') -> Underflow: (0x32 - 0x33) & 0xFF = 255 >= 7 -> Fallback 85
      expect(ModelRegistry.detectModel(0x32, 0x32), equals(85));
    });

    test('QL Series Model Detection (MD-QL-01..03)', () {
      // MD-QL-01: 0x34 ('4'), 0x33 ('3') -> Base index 0 -> ID 17 (QL-580N)
      expect(ModelRegistry.detectModel(0x34, 0x33), equals(17));
      expect(ModelRegistry.convertToString(17), equals('QL-580N'));

      // MD-QL-02: 0x34 ('4'), 0x37 ('7') -> Index 4 -> ID 19 (QL-720NW)
      expect(ModelRegistry.detectModel(0x34, 0x37), equals(19));
      expect(ModelRegistry.convertToString(19), equals('QL-720NW'));

      // MD-QL-03: 0x34 ('4'), 0x45 ('E') -> Max index 18 -> ID 56 (QL-1115NWB)
      expect(ModelRegistry.detectModel(0x34, 0x45), equals(56));
      expect(ModelRegistry.convertToString(56), equals('QL-1115NWB'));
      // Underflow & overflow checks
      expect(ModelRegistry.detectModel(0x34, 0x32), equals(85));
      expect(ModelRegistry.detectModel(0x34, 0x46), equals(85));
    });

    test('TD Series Model Detection (MD-TD-01..02)', () {
      // MD-TD-01: 0x35 ('5'), 0x31 ('1') -> Base index 0 -> ID 26 (TD-4000)
      expect(ModelRegistry.detectModel(0x35, 0x31), equals(26));
      expect(ModelRegistry.convertToString(26), equals('TD-4000'));

      // MD-TD-02: 0x35 ('5'), 0x48 ('H') -> Max index 23 -> ID 84 (TD-2135NWB)
      expect(ModelRegistry.detectModel(0x35, 0x48), equals(84));
      expect(ModelRegistry.convertToString(84), equals('TD-2135NWB'));
      expect(ModelRegistry.detectModel(0x35, 0x30), equals(85));
      expect(ModelRegistry.detectModel(0x35, 0x49), equals(85));
    });

    test('PJ Series Model Detection (MD-PJ-01..02)', () {
      // MD-PJ-01: 0x36 ('6'), 0x35 ('5') -> Base index 0 -> ID 33 (PJ-673)
      expect(ModelRegistry.detectModel(0x36, 0x35), equals(33));
      expect(ModelRegistry.convertToString(33), equals('PJ-673'));

      // MD-PJ-02: 0x36 ('6'), 0x47 ('G') -> Max index 18 -> ID 79 (PJ-883)
      expect(ModelRegistry.detectModel(0x36, 0x47), equals(79));
      expect(ModelRegistry.convertToString(79), equals('PJ-883'));
      expect(ModelRegistry.detectModel(0x36, 0x34), equals(85));
      expect(ModelRegistry.detectModel(0x36, 0x48), equals(85));
    });

    test('RJ Series Model Detection & Unknown Series Fallback (MD-RJ-01..02, MD-ERR-01)', () {
      // MD-RJ-01: 0x37 ('7'), 0x31 ('1') -> Base index 0 -> ID 13 (RJ-4030)
      expect(ModelRegistry.detectModel(0x37, 0x31), equals(13));
      expect(ModelRegistry.convertToString(13), equals('RJ-4030'));

      // MD-RJ-02: 0x37 ('7'), 0x46 ('F') -> Max index 21 -> ID 71 (RJ-3250WB)
      expect(ModelRegistry.detectModel(0x37, 0x46), equals(71));
      expect(ModelRegistry.convertToString(71), equals('RJ-3250WB'));
      expect(ModelRegistry.detectModel(0x37, 0x30), equals(85));

      // MD-ERR-01: Unknown series 0x39 ('9') -> Fallback 85
      expect(ModelRegistry.detectModel(0x39, 0x30), equals(85));
    });

    test('Golden Fixture Parity against C++ enum Model (0..85) and bf::element::ModelName (0..101)', () async {
      // 1. C++ enum Model (0..85) from PrinterSpecBuilder::getPrinterSpec (0x001e13c0) & detect*Model
      expect(ModelRegistry.models.length, equals(86));
      for (int id = 0; id < 86; id++) {
        expect(ModelRegistry.byId(id).id, equals(id));
        expect(ModelRegistry.convertToString(id), isNotEmpty);
      }

      // Unassigned C++ enum Model slots 43, 44 and fallback 85 resolve to UNSUPPORTED
      expect(ModelRegistry.byId(43).name, equals('UNSUPPORTED'));
      expect(ModelRegistry.byId(44).name, equals('UNSUPPORTED'));
      expect(ModelRegistry.byId(85).name, equals('UNSUPPORTED'));

      // C++ precedence: ID 33 is PJ-673
      expect(ModelRegistry.byId(33).name, equals('PJ-673'));
      expect(PrinterSpec.forModel(33).modelName, equals('PJ-673'));
      expect(PrinterSpec.forModel(33).resolutionX, equals(300));
      expect(PrinterSpec.forModel(33).printHeadPins, equals(2464));

      // Verify QL-820NWBc alias resolves to ID 53 (QL-820NWB)
      expect(ModelRegistry.findByName('QL-820NWBc')?.id, equals(53));
      expect(ModelRegistry.findByName('QL_820NWBc')?.id, equals(53));

      // 2. C++ bf::element::ModelName::Number (0..101, 102 = '__Null') from 0x0026d0f0 / 0x0026d450
      expect(ModelRegistry.modelNameTable.length, equals(102));
      for (int n = 0; n < 102; n++) {
        final name = ModelRegistry.convertModelNameToString(n);
        expect(name, isNot(equals('__Null')));
        expect(ModelRegistry.convertModelNameToNumber(name), equals(n));
        expect(ModelRegistry.byModelNameNumber(n).name, equals(name));
      }
      expect(ModelRegistry.convertModelNameToString(102), equals('__Null'));

      // Verify the 5 additional TD-2000 models from PrinterSpecBuilder::getPrinterSpec (param_3 = 80..84)
      expect(ModelRegistry.byId(80).name, equals('TD-2030A'));
      expect(ModelRegistry.byId(81).name, equals('TD-2125N'));
      expect(ModelRegistry.byId(82).name, equals('TD-2125NWB'));
      expect(ModelRegistry.byId(83).name, equals('TD-2135N'));
      expect(ModelRegistry.byId(84).name, equals('TD-2135NWB'));

      final td2030Spec = PrinterSpec.forModel(80);
      expect(td2030Spec.modelName, equals('TD-2030A'));
      expect(td2030Spec.resolutionX, equals(300));
      expect(td2030Spec.printHeadPins, equals(672));

      final td2125Spec = PrinterSpec.forModel(81);
      expect(td2125Spec.modelName, equals('TD-2125N'));
      expect(td2125Spec.resolutionX, equals(203));
      expect(td2125Spec.printHeadPins, equals(448));

      final td2135NwbSpec = PrinterSpec.forModel(84);
      expect(td2135NwbSpec.modelName, equals('TD-2135NWB'));
      expect(td2135NwbSpec.resolutionX, equals(300));
      expect(td2135NwbSpec.printHeadPins, equals(672));
      expect(td2135NwbSpec.supportedPorts, contains(PrinterPortType.ble));

      final ptJson = jsonDecode(
        await File('test/fixtures/model_detection/pt_models.json').readAsString(),
      ) as Map<String, dynamic>;
      final ptTable = (ptJson['table'] as List<dynamic>).cast<int>();
      for (int i = 0; i < ptTable.length; i++) {
        expect(ModelRegistry.detectModel(0x30, 0x66 + i), equals(ptTable[i]));
      }

      final qlJson = jsonDecode(
        await File('test/fixtures/model_detection/ql_models.json').readAsString(),
      ) as Map<String, dynamic>;
      final qlTable = (qlJson['table'] as List<dynamic>).cast<int>();
      for (int i = 0; i < qlTable.length; i++) {
        expect(ModelRegistry.detectModel(0x34, 0x33 + i), equals(qlTable[i]));
      }
    });

    test('PaperBuilder & PrinterSpecBuilder::parsePaperKind Parity across all C++ enum Model IDs', () {
      // 1. Every PaperProfile in PaperDatabase has paperId == enumId matching C++ (1..64, 254, plus 301 for RJ fallback)
      for (final profile in PaperDatabase.allProfiles) {
        expect(profile.paperId, equals(profile.enumId));
      }

      // 2. Verify exact paperKindFlags and PaperBuilder::createPaperList (0x001dba70) per model:
      // MW-140BT (0) -> 0x00001 (A7: ID 6)
      expect(PrinterSpec.forModel(0).paperKindFlags, equals(0x00001));
      expect(PaperDatabase.getPaperList(0).map((p) => p.paperId).toList(), equals([6]));

      // MW-260 (2) -> 0x00002 (A6: ID 7)
      expect(PrinterSpec.forModel(2).paperKindFlags, equals(0x00002));
      expect(PaperDatabase.getPaperList(2).map((p) => p.paperId).toList(), equals([7]));

      // PJ-773 (29, 300 DPI) & PJ-762 (27, 200 DPI) -> 0x00004 (Cut-sheet mode 2, Roll mode 1, Perforated Roll mode 3)
      expect(PrinterSpec.forModel(29).paperKindFlags, equals(0x00004));
      final pj300Sheet = PaperDatabase.getPaperList(29, pjPaperKind: 2);
      final pj300Roll = PaperDatabase.getPaperList(29, pjPaperKind: 1);
      final pj300Perf = PaperDatabase.getPaperList(29, pjPaperKind: 3);
      expect(pj300Sheet.map((p) => p.paperId).toList(), equals([1, 2, 3, 4, 5, 254]));
      expect(pj300Sheet.firstWhere((p) => p.paperId == 3).marginTopDots, equals(152));
      expect(pj300Roll.firstWhere((p) => p.paperId == 3).marginTopDots, equals(70));
      expect(pj300Perf.firstWhere((p) => p.paperId == 3).marginTopDots, equals(190));

      final pj200Sheet = PaperDatabase.getPaperList(27, pjPaperKind: 2);
      final pj200Roll = PaperDatabase.getPaperList(27, pjPaperKind: 1);
      final pj200Perf = PaperDatabase.getPaperList(27, pjPaperKind: 3);
      expect(pj200Sheet.firstWhere((p) => p.paperId == 1).paperWidthDots, equals(1653));
      expect(pj200Sheet.firstWhere((p) => p.paperId == 3).marginTopDots, equals(101));
      expect(pj200Roll.firstWhere((p) => p.paperId == 3).marginTopDots, equals(47));
      expect(pj200Perf.firstWhere((p) => p.paperId == 1).widthDots, equals(1600));
      expect(pj200Perf.firstWhere((p) => p.paperId == 3).marginTopDots, equals(134));

      // QL-820NWB (53) -> 0x00010 (createQLPaperList + createQL2ColorPaperList = 24 profiles including W62RB ID 38)
      expect(PrinterSpec.forModel(53).paperKindFlags, equals(0x00010));
      final ql820Papers = PaperDatabase.getPaperList(53);
      expect(ql820Papers.length, equals(24));
      expect(ql820Papers.any((p) => p.paperId == 38), isTrue);

      // QL-1110NWB (55) -> 0x00400 (createQL1000PaperList = 29 profiles, no W62RB ID 38)
      expect(PrinterSpec.forModel(55).paperKindFlags, equals(0x00400));
      final ql1110Papers = PaperDatabase.getPaperList(55);
      expect(ql1110Papers.length, equals(29));
      expect(ql1110Papers.any((p) => p.paperId == 49), isTrue); // W103
      expect(ql1110Papers.any((p) => p.paperId == 38), isFalse);

      // PT-P910BT (68) -> 0x00800 (createPTCUBE3PaperList = 7 TZe profiles: 11, 22, 18, 19, 20, 21, 28; no HSe/FLe)
      expect(PrinterSpec.forModel(68).paperKindFlags, equals(0x00800));
      expect(
        PaperDatabase.getPaperList(68).map((p) => p.paperId).toSet(),
        equals({11, 18, 19, 20, 21, 22, 28}),
      );

      // PT-E550W (23) -> 0x10020 (createPTPaperList + createPTHS3PaperList = 15 profiles)
      expect(PrinterSpec.forModel(23).paperKindFlags, equals(0x10020));
      expect(PaperDatabase.getPaperList(23).length, equals(15));

      // PT-E500 (58) & PT-P710BT (57) -> 0x00020 (createPTPaperList = 11 profiles, no HS3)
      expect(PrinterSpec.forModel(58).paperKindFlags, equals(0x00020));
      expect(PaperDatabase.getPaperList(58).length, equals(11));
      expect(PaperDatabase.getPaperList(57).length, equals(11));

      // PT-D410 (72) -> 0x01000 (createPT18PaperList = 9 profiles, includes W3_5 ID 18)
      expect(PrinterSpec.forModel(72).paperKindFlags, equals(0x01000));
      expect(PaperDatabase.getPaperList(72).length, equals(9));
      expect(PaperDatabase.getPaperList(72).any((p) => p.paperId == 18), isTrue);

      // PT-D460BT (73) -> 0x09000 (createPT18PaperList + 0x08000 removePT3_5mmFromPaperList = 8 profiles, W3_5 ID 18 removed!)
      expect(PrinterSpec.forModel(73).paperKindFlags, equals(0x09000));
      expect(PaperDatabase.getPaperList(73).length, equals(8));
      expect(PaperDatabase.getPaperList(73).any((p) => p.paperId == 18), isFalse);

      // PT-D610BT (74) -> 0x08020 (createPTPaperList + 0x08000 removePT3_5mmFromPaperList = 10 profiles, W3_5 ID 18 removed!)
      expect(PrinterSpec.forModel(74).paperKindFlags, equals(0x08020));
      expect(PaperDatabase.getPaperList(74).length, equals(10));
      expect(PaperDatabase.getPaperList(74).any((p) => p.paperId == 18), isFalse);

      // PT-E850TKW (37) & PT-P950NW (40) -> 0x20380 (PT36 12 + Tube 7 + FLe 1 + PT36HS3 5 = 25 profiles)
      expect(PrinterSpec.forModel(37).paperKindFlags, equals(0x20380));
      expect(PaperDatabase.getPaperList(37).length, equals(25));
      expect(PaperDatabase.getPaperList(40).length, equals(25));
    });
  });
}
