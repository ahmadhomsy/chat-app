import 'package:chat_app/app.dart';
import 'package:chat_app/core/bootstrap/bootstrap.dart';

void main() async {
  await Bootstrap.runWithSentry(
    environment: 'production',
    app: const MyApp(),
  );
}
