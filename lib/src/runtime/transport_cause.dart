// Browsers generally hide the underlying network or TLS error.
bool isTlsFailure(Object? cause) => false;
bool isSocketFailure(Object? cause) => false;
