import 'models.dart';
import 'models.g.dart';

// The signed-in account affects the response but isn't a query variable.
typedef DepartureKey = ({String accountId, NextDeparture query});

void main() {
  // A local time near midnight still belongs to the selected calendar day.
  final query = NextDeparture(
    day: ServiceDay(DateTime(2040, 2, 29, 0, 15)),
    after: const ClockTime(9, 0),
  );
  print(query.variables);
  final cache = <DepartureKey, NextDepartureData>{
    (accountId: 'reader', query: query): query.decode({
      'departure': {'day': '2040-02-29', 'time': '09:45'},
    }),
  };
  // A fresh query uses the same calendar fields as the original selection.
  final restored = NextDeparture(
    day: readDay('2040-02-29'),
    after: readClock('09:00'),
  );
  final departure = cache[(accountId: 'reader', query: restored)]!.departure;
  final ServiceDay day = departure.day;
  final ClockTime time = departure.time;
  print('Departure ${writeDay(day)} at ${writeClock(time)}');
}
