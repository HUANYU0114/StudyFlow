enum SyncFailureKind {
  directory,
  authentication,
  pairingCode,
  space,
  password,
  integrity,
  protocol,
}

class SyncDataException extends FormatException {
  const SyncDataException(this.kind, super.message);
  final SyncFailureKind kind;
}
