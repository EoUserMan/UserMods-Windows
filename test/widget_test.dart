import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usermods/main.dart';

void main() {
  testWidgets('UserMods desktop shell renders', (tester) async {
    await tester.pumpWidget(const UserModsApp());
    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.text('Perfis'), findsWidgets);
  });
}
