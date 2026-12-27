import 'models.dart';
import 'models.g.dart';

typedef DepartureKey = ({String accountId, String day, String after});

// Use the calendar date and minute sent to the server. The signed-in account
// also affects the response, even though it isn't a query variable.
DepartureKey departureKey(String accountId, NextDeparture query) => (
  accountId: accountId,
  day: writeDay(query.day),
  after: writeClock(query.after),
);

void main() {
  // A local time near midnight still belongs to the selected calendar day.
  final query = NextDeparture(
    day: ServiceDay(DateTime(2040, 2, 29, 0, 15)),
    after: const ClockTime(9, 0),
  );
  print(query.variables);
  final cache = <DepartureKey, NextDepartureData>{
    departureKey('reader', query): query.decode({
      'departure': {'day': '2040-02-29', 'time': '09:45'},
    }),
  };
  // Restoring midnight changes the timestamp, but the cache key stays the same.
  final restored = NextDeparture(
    day: readDay('2040-02-29'),
    after: readClock('09:00'),
  );
  final departure = cache[departureKey('reader', restored)]!.departure;
  final ServiceDay day = departure.day;
  final ClockTime time = departure.time;
  print('Departure ${writeDay(day)} at ${writeClock(time)}');
  // At sign-out, discard this account's entries.
  cache.removeWhere((key, _) => key.accountId == 'reader');
}
