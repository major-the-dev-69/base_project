import 'package:base_proj/services/connectivity_service.dart';
import 'package:base_proj/services/firebase_notification_services.dart';
import 'package:base_proj/services/permission_service.dart';
import 'package:base_proj/services/session_service.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../core/network/api_services.dart';

Future<void> initApp() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FCMService.initializeFirebase();
  await Get.putAsync(() => SessionService.init());
  Get.put(ApiServices());
  Get.put(PermissionService());
  await Get.putAsync(() => ConnectivityService().init());
  await Get.putAsync(() => FCMService().init());
}
