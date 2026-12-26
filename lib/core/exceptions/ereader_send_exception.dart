/// The server's own, already localized reason why a book was not sent.
class EReaderSendException implements Exception {
  final String message;

  const EReaderSendException(this.message);

  @override
  String toString() => message;
}
