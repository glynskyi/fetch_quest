import 'dart:io';

bool isTlsFailure(Object? cause) => cause is TlsException;
bool isSocketFailure(Object? cause) => cause is SocketException;
