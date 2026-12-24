import 'tls_ca_store.dart';

/// Creates the non-IO [TlsCaStore] stub ([NoopTlsCaStore]).
TlsCaStore createPlatformTlsCaStore() => const NoopTlsCaStore();
