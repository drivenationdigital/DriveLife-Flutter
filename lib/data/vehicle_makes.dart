/// Every make the garage offers, split by what the thing is.
///
/// ── WHY TWO LISTS AND NOT ONE ───────────────────────────────────────
///
/// Because 8 names are on BOTH: BMW, Honda, KTM, Suzuki, Triumph, Yamaha, Peugeot and Ariel.
/// Triumph cars and Triumph motorcycles are not the same company in any
/// sense a reader cares about, and a single 286-entry dropdown would ask
/// somebody to scroll past a hundred bike marques to reach Vauxhall.
///
/// Splitting them also makes the marque GROUPS work. The group rules
/// match on `make` alone, so without a type column every Street Triple
/// lands in the same group as every Spitfire - and nothing downstream
/// could ever separate them, because the information was never
/// captured.
///
/// ── THEY ARE NOT A VALIDATION ───────────────────────────────────────
///
/// Both end in "Other / Not Listed", and model and variant are free
/// text beside them. A list like this is always out of date within the
/// year; the point of it is CONSISTENT SPELLING for the common cases,
/// so that "Mercedes-Benz", "Mercedes" and "merc" are one marque in the
/// group rules rather than three.
library;

/// What a garage entry is. Stored on the vehicle as 'car' or 'bike'.
enum VehicleType {
  car,
  bike;

  /// The stored value. Deliberately short and lowercase: it goes in a
  /// VARCHAR(8) column and into group rules.
  String get stored => name;

  /// What the picker calls it.
  String get label => this == VehicleType.car ? 'Car' : 'Motorbike';

  /// The stored value back again, falling back to car.
  ///
  /// Car rather than null because every vehicle added before this
  /// existed is a car as far as anybody knew, and an empty type on an
  /// old row must not read as "unknown kind of thing".
  static VehicleType fromStored(Object? raw) {
    return '$raw'.trim().toLowerCase() == 'bike'
        ? VehicleType.bike
        : VehicleType.car;
  }
}

/// The last entry on every list.
///
/// Its own constant so the two lists cannot drift on the wording - the
/// server matches makes as text, and "Other" and "Other / Not Listed"
/// would be two different marques.
const String kOtherMake = 'Other / Not Listed';

/// Car makes, as the add-vehicle form has always had them.
const List<String> kCarMakes = [
  'Abarth',
  'AC',
  'AK',
  'Alfa Romeo',
  'Alpine',
  'Alvis',
  'Ariel',
  'Aston Martin',
  'Audi',
  'Austin',
  'BAC',
  'Beauford',
  'Bentley',
  'BMW',
  'Bowler',
  'Bramwith',
  'Bugatti',
  'Buick',
  'BYD',
  'Cadillac',
  'Caterham',
  'Chesil',
  'Chevrolet',
  'Chrysler',
  'Citroen',
  'Corbin',
  'Corvette',
  'CUPRA',
  'Dacia',
  'Daewoo',
  'Daihatsu',
  'Daimler',
  'Datsun',
  'Dax',
  'Dodge',
  'DS AUTOMOBILES',
  'E-COBRA',
  'Ferrari',
  'Fiat',
  'Fisker',
  'Ford',
  'Gardner Douglas',
  'Genesis',
  'GMC',
  'Great Wall',
  'GWM ORA',
  'Hillman',
  'Honda',
  'Hummer',
  'Hyundai',
  'INEOS',
  'Infiniti',
  'ISO',
  'Isuzu',
  'Iveco',
  'JAECOO',
  'Jaguar',
  'Jeep',
  'Jensen',
  'KGM',
  'Kia',
  'KTM',
  'Lada',
  'Lamborghini',
  'Lancia',
  'Land Rover',
  'Leapmotor',
  'LEVC',
  'Lexus',
  'Leyland',
  'Lincoln',
  'Lotus',
  'Mahindra',
  'Marcos',
  'Maserati',
  'MAXUS',
  'Maybach',
  'Mazda',
  'McLaren',
  'Mercedes-Benz',
  'Mercury',
  'MG',
  'Micro',
  'MINI',
  'Mitsubishi',
  'Mitsuoka',
  'MK',
  'MOKE',
  'Morgan',
  'Morris',
  'Nardini',
  'NG',
  'Nissan',
  'Noble',
  'Omoda',
  'Opel',
  'Perodua',
  'Peugeot',
  'PGO',
  'Pilgrim',
  'Plymouth',
  'Polestar',
  'Pontiac',
  'Porsche',
  'Proton',
  'Radical',
  'Rage',
  'Ram',
  'Rayvolution',
  'RCR',
  'Reliant',
  'Renault',
  'Replica',
  'Riley',
  'Robin Hood',
  'Rolls-Royce',
  'Rover',
  'Saab',
  'SEAT',
  'Shelby',
  'Skoda',
  'Skywell',
  'Smart',
  'SsangYong',
  'Subaru',
  'Suzuki',
  'Tesla',
  'Tiger',
  'Toyota',
  'Triumph',
  'TVR',
  'Ultima',
  'Vauxhall',
  'Volkswagen',
  'Volvo',
  'VRS',
  'Westfield',
  'Yamaha',
  'Zenos',
  kOtherMake,
];

/// Motorbike, scooter and moped makes.
///
/// Historic marques (BSA, Velocette, Brough Superior) are in on
/// purpose: a garage is as much about what somebody keeps in a shed as
/// what they commute on.
const List<String> kBikeMakes = [
  'Aermacchi',
  'AJP',
  'AJS',
  'Aprilia',
  'Arch',
  'Ariel',
  'Bajaj',
  'Benda',
  'Benelli',
  'Beta',
  'Bimota',
  'Bluroc',
  'BMW',
  'Boss Hoss',
  'Brixton',
  'Brough Superior',
  'BSA',
  'Buell',
  'Bultaco',
  'Cagiva',
  'Cake',
  'Can-Am',
  'CCM',
  'CFMoto',
  'Cleveland CycleWerks',
  'Confederate',
  'Cotton',
  'Crighton',
  'CZ',
  'Daelim',
  'Derbi',
  'DKW',
  'DOT',
  'Douglas',
  'Ducati',
  'Electric Motion',
  'Energica',
  'Excelsior',
  'Fantic',
  'FB Mondial',
  'Francis-Barnett',
  'Garelli',
  'GasGas',
  'Gilera',
  'Greeves',
  'Hanway',
  'Harley-Davidson',
  'Herald',
  'Hero',
  'Hesketh',
  'Honda',
  'Horex',
  'Horwin',
  'Husaberg',
  'Husqvarna',
  'Hyosung',
  'Indian',
  'Italjet',
  'James',
  'Janus',
  'Jawa',
  'Kawasaki',
  'Keeway',
  'Kove',
  'KTM',
  'Kymco',
  'Lambretta',
  'Langen',
  'Laverda',
  'Lexmoto',
  'Lifan',
  'LiveWire',
  'Loncin',
  'Maeving',
  'Magni',
  'Maico',
  'Malaguti',
  'Mash',
  'Matchless',
  'Métisse',
  'Montesa',
  'Morbidelli',
  'Moto Guzzi',
  'Moto Morini',
  'Motobécane',
  'Motorini',
  'Mutt',
  'MV Agusta',
  'MZ',
  'Neco',
  'NIU',
  'Norton',
  'NSU',
  'Oset',
  'Ossa',
  'Panther',
  'Paton',
  'Peugeot',
  'Piaggio',
  'Puch',
  'QJMotor',
  'Rickman',
  'Rieju',
  'Royal Alloy',
  'Royal Enfield',
  'Rudge',
  'Sachs',
  'Sanglas',
  'Scomadi',
  'Scorpa',
  'Scott',
  'Segway',
  'Sherco',
  'Silence',
  'Simson',
  'Sinnis',
  'Stark Future',
  'Sunbeam',
  'Super Soco',
  'Sur-Ron',
  'Suzuki',
  'SWM',
  'SYM',
  'Talaria',
  'TM Racing',
  'TRS',
  'Triumph',
  'TVS',
  'Ural',
  'Velocette',
  'Verge',
  'Vertigo',
  'Vespa',
  'Victory',
  'Vincent',
  'Vmoto',
  'Voge',
  'Voxan',
  'Vyrus',
  'WK Bikes',
  'Yadea',
  'Yamaha',
  'Zero',
  'Zongshen',
  'Zontes',
  'Zündapp',
  kOtherMake,
];

/// The makes for one kind of vehicle.
List<String> makesFor(VehicleType type) =>
    type == VehicleType.bike ? kBikeMakes : kCarMakes;

/// Both lists, de-duplicated, for matching a scan result against.
///
/// A photo scan guesses the TYPE as well as the make, so the make it
/// returns has to be matched before the type is settled - against
/// everything, not against whichever list happens to be showing.
final List<String> kAllMakes = <String>{...kCarMakes, ...kBikeMakes}.toList()
  ..sort((a, b) {
    // "Other / Not Listed" belongs at the end of a list somebody reads.
    // This one is only ever matched against, but a sorted list with it
    // in the middle reads as a bug to the next person.
    if (a == kOtherMake) return 1;
    if (b == kOtherMake) return -1;
    return a.toLowerCase().compareTo(b.toLowerCase());
  });
