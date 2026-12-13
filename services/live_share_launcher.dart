import 'package:url_launcher/url_launcher.dart';

Uri buildLiveShareJoinUri(String liveShareUrl) {
  final liveShareUri = Uri.tryParse(liveShareUrl);
  if (liveShareUri == null ||
      liveShareUri.scheme != 'https' ||
      liveShareUri.host.isEmpty) {
    throw FormatException('Invalid Live Share URL.');
  }

  return Uri(
    scheme: 'vscode',
    host: 'ms-vsliveshare.vsliveshare',
    path: '/join',
    queryParameters: {'vslsLink': liveShareUrl},
  );
}

Future<bool> openLiveShareInVsCode(String liveShareUrl) {
  return launchUrl(
    buildLiveShareJoinUri(liveShareUrl),
    mode: LaunchMode.externalApplication,
  );
}
