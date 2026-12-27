// The form holds text, while the API expects a nonnegative integer.
String readSeats(int value) => value.toString();

// An existing form converter uses null to signal invalid text.
// The scalar mapping prevents that null from clearing a saved capacity.
int? writeSeats(String text) =>
    RegExp(r'^[0-9]{1,6}$').hasMatch(text) ? int.tryParse(text) : null;
