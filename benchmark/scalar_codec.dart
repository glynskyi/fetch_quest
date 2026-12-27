// Avoid parsing and allocation so the generated encoder does most of the work.
int readSeats(int value) => value;
int? writeSeats(int value) => value < 0 ? null : value;
