import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../config/local_secrets.dart';

class CloudinaryUploadResult {
  final String secureUrl;
  final String publicId;
  final int bytes;

  const CloudinaryUploadResult({
    required this.secureUrl,
    required this.publicId,
    required this.bytes,
  });
}

/// Uploads custom alarm ringtones to Cloudinary across both Android and Web.
class CloudinaryService {
  CloudinaryService._();
  static final CloudinaryService instance = CloudinaryService._();

  static const String _cloudName = LocalSecrets.cloudinaryCloudName;
  static const String _apiKey = LocalSecrets.cloudinaryApiKey;
  static const String _apiSecret = LocalSecrets.cloudinaryApiSecret;
  static const String _uploadPreset = LocalSecrets.cloudinaryUploadPreset;

  Uri get _uploadUri =>
      Uri.parse('https://api.cloudinary.com/v1_1/$_cloudName/auto/upload');

  Future<CloudinaryUploadResult> uploadAudioBytes(
    Uint8List bytes, {
    required String filename,
    required String publicId,
  }) async {
    final unsignedReq = http.MultipartRequest('POST', _uploadUri)
      ..fields['upload_preset'] = _uploadPreset
      ..fields['folder'] = 'sync_alarm_ringtones'
      ..fields['public_id'] = publicId
      ..files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: filename),
      );

    final unsignedResp = await unsignedReq.send();
    final unsignedBody = await unsignedResp.stream.bytesToString();

    if (unsignedResp.statusCode >= 200 && unsignedResp.statusCode < 300) {
      final json = jsonDecode(unsignedBody) as Map<String, dynamic>;
      return CloudinaryUploadResult(
        secureUrl: json['secure_url'] as String,
        publicId: json['public_id'] as String? ?? publicId,
        bytes: (json['bytes'] as num?)?.toInt() ?? bytes.length,
      );
    }

    final timestamp = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    const folder = 'sync_alarm_ringtones';
    final paramsToSign =
        'folder=$folder&public_id=$publicId&timestamp=$timestamp&upload_preset=$_uploadPreset$_apiSecret';
    final signature = sha1.convert(utf8.encode(paramsToSign)).toString();

    final signedReq = http.MultipartRequest('POST', _uploadUri)
      ..fields['api_key'] = _apiKey
      ..fields['timestamp'] = timestamp
      ..fields['signature'] = signature
      ..fields['upload_preset'] = _uploadPreset
      ..fields['folder'] = folder
      ..fields['public_id'] = publicId
      ..files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: filename),
      );

    final signedResp = await signedReq.send();
    final signedBody = await signedResp.stream.bytesToString();

    if (signedResp.statusCode >= 200 && signedResp.statusCode < 300) {
      final json = jsonDecode(signedBody) as Map<String, dynamic>;
      return CloudinaryUploadResult(
        secureUrl: json['secure_url'] as String,
        publicId: json['public_id'] as String? ?? publicId,
        bytes: (json['bytes'] as num?)?.toInt() ?? bytes.length,
      );
    }

    throw Exception(
      'Upload Cloudinary gagal (${signedResp.statusCode}): $signedBody',
    );
  }
}
