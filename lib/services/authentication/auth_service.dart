import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';

import '../../models/app_user.dart';

/// Authentication contract supporting Firebase Auth and local preview fallback.
abstract class AuthService {
  Stream<AppUser?> get authStateChanges;
  AppUser? get currentUser;
  bool get isFirebaseBacked;

  Future<AppUser> signInWithEmail({
    required String email,
    required String password,
  });

  Future<AppUser> registerWithEmail({
    required String email,
    required String password,
    required String displayName,
  });

  Future<void> sendPasswordResetEmail(String email);
  Future<String?> getIdToken();
  Future<void> signOut();
}

class FirebaseAuthService implements AuthService {
  FirebaseAuthService({FirebaseAuth? auth})
      : _auth = auth ?? FirebaseAuth.instance;

  final FirebaseAuth _auth;

  @override
  bool get isFirebaseBacked => true;

  @override
  AppUser? get currentUser => _mapUser(_auth.currentUser);

  @override
  Stream<AppUser?> get authStateChanges =>
      _auth.authStateChanges().map(_mapUser);

  AppUser? _mapUser(User? user) {
    if (user == null) return null;
    return AppUser(
      uid: user.uid,
      email: user.email ?? '',
      displayName: (user.displayName?.trim().isNotEmpty ?? false)
          ? user.displayName!.trim()
          : (user.email?.split('@').first ?? 'EchoLink User'),
      emailVerified: user.emailVerified,
    );
  }

  @override
  Future<AppUser> signInWithEmail({
    required String email,
    required String password,
  }) async {
    final cred = await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    final mapped = _mapUser(cred.user);
    if (mapped == null) {
      throw FirebaseAuthException(
        code: 'user-not-found',
        message: 'Unable to load user profile after sign-in.',
      );
    }
    return mapped;
  }

  @override
  Future<AppUser> registerWithEmail({
    required String email,
    required String password,
    required String displayName,
  }) async {
    final cred = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    await cred.user?.updateDisplayName(displayName.trim());
    await cred.user?.reload();
    final mapped = _mapUser(_auth.currentUser ?? cred.user);
    if (mapped == null) {
      throw FirebaseAuthException(
        code: 'registration-failed',
        message: 'Account was created but profile could not be loaded.',
      );
    }
    return mapped;
  }

  @override
  Future<void> sendPasswordResetEmail(String email) async {
    await _auth.sendPasswordResetEmail(email: email.trim());
  }

  @override
  Future<String?> getIdToken() async {
    return _auth.currentUser?.getIdToken();
  }

  @override
  Future<void> signOut() => _auth.signOut();
}

/// Local preview auth used only when Firebase is not configured on this build.
class LocalPreviewAuthService implements AuthService {
  final _controller = StreamController<AppUser?>.broadcast();
  AppUser? _user;

  @override
  bool get isFirebaseBacked => false;

  @override
  AppUser? get currentUser => _user;

  @override
  Stream<AppUser?> get authStateChanges => _controller.stream;

  @override
  Future<AppUser> signInWithEmail({
    required String email,
    required String password,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (password.length < 6) {
      throw Exception('Password must be at least 6 characters.');
    }
    _user = AppUser(
      uid: 'preview-${email.trim().toLowerCase().hashCode.abs()}',
      email: email.trim(),
      displayName: email.trim().split('@').first,
      emailVerified: true,
    );
    _controller.add(_user);
    return _user!;
  }

  @override
  Future<AppUser> registerWithEmail({
    required String email,
    required String password,
    required String displayName,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    _user = AppUser(
      uid: 'preview-${email.trim().toLowerCase().hashCode.abs()}',
      email: email.trim(),
      displayName: displayName.trim(),
      emailVerified: true,
    );
    _controller.add(_user);
    return _user!;
  }

  @override
  Future<void> sendPasswordResetEmail(String email) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }

  @override
  Future<String?> getIdToken() async => null;

  @override
  Future<void> signOut() async {
    _user = null;
    _controller.add(null);
  }
}
