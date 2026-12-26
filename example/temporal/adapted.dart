import 'models.dart';
import 'models.g.dart';

void main() {
  // A local time near midnight still belongs to the selected calendar day.
  final query = NextDeparture(
    day: ServiceDay(DateTime(2040, 2, 29, 0, 15)),
    after: const ClockTime(9, 0),
  );
  print(query.variables);
  final departure = query.decode({
    'departure': {'day': '2040-02-29', 'time': '09:45'},
  }).departure;
  final ServiceDay day = departure.day;
  final ClockTime time = departure.time;
  print('Departure ${writeDay(day)} at ${writeClock(time)}');
}
