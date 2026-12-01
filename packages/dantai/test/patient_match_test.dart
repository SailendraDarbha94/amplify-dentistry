import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:test/test.dart';

void main() {
  // Recently seen first, as the app passes them.
  const clinic = <NamedPatient>[
    (id: 'p1', name: 'Ramesh'),
    (id: 'p2', name: 'Suresh Kumar'),
    (id: 'p3', name: 'Ramesh Kumar'),
    (id: 'p4', name: 'Rakesh Sharma'),
    (id: 'p5', name: 'Sailendra Darbha'),
    (id: 'p6', name: 'Lakshmi Devi'),
    (id: 'p7', name: 'रमेश'),
    (id: 'p8', name: 'Asha Rao'),
  ];

  test('offers the patients whose name agrees, the fuller match first', () {
    final both = matchPatients('Ramesh Kumar', clinic);
    expect(both.ids, ['p3', 'p1']);
    expect(both.similarOnly, isFalse);

    // One part said: every Ramesh, in the order they came.
    expect(matchPatients('Ramesh', clinic).ids, ['p1', 'p3']);
    // A surname alone offers everyone who carries it.
    expect(matchPatients('Kumar', clinic).ids, ['p2', 'p3']);
  });

  test('a name on file in another spelling is found', () {
    expect(matchPatients('Shailendra', clinic).ids, ['p5']);
    expect(matchPatients('Mrs Laxmi', clinic).ids, ['p6']);
    expect(matchPatients('asha RAO', clinic).ids, ['p8']);
  });

  test('look-alikes are offered only when no name agrees', () {
    // Misheard: nobody is called Rajesh; three names are a letter away.
    final misheard = matchPatients('Rajesh', clinic);
    expect(misheard.similarOnly, isTrue);
    expect(misheard.ids, ['p1', 'p3', 'p4']);

    // Ramesh exists, so Rakesh is not offered beside him.
    expect(matchPatients('Ramesh', clinic).ids, isNot(contains('p4')));

    // A different first name with a surname on file: the family, marked.
    final family = matchPatients('Anita Kumar', clinic);
    expect(family.similarOnly, isTrue);
    expect(family.ids, ['p2', 'p3']);
  });

  test('short names are not compared loosely', () {
    const short = <NamedPatient>[
      (id: 'a', name: 'Ravi'),
      (id: 'b', name: 'Raj'),
    ];
    expect(matchPatients('Rani', short).ids, ['a']);
    expect(matchPatients('Ram', short).isEmpty, isTrue);
  });

  test('nobody fits', () {
    final none = matchPatients('Zubin Mehta', clinic);
    expect(none.isEmpty, isTrue);
    expect(none.similarOnly, isFalse);
    expect(matchPatients('', clinic).isEmpty, isTrue);
    expect(matchPatients('Mr', clinic).isEmpty, isTrue);
    expect(matchPatients('रमेश', clinic).isEmpty, isTrue);
    expect(matchPatients('Ramesh', const []).isEmpty, isTrue);
  });

  test('the list is cut at the limit and says how many are left', () {
    final many = <NamedPatient>[
      for (var i = 0; i < 8; i++) (id: 'k$i', name: 'Patient$i Reddy'),
    ];
    final cut = matchPatients('Reddy', many, limit: 5);
    expect(cut.ids, ['k0', 'k1', 'k2', 'k3', 'k4']);
    expect(cut.more, 3);
    expect(matchPatients('Reddy', many, limit: 10).more, 0);
  });
}
