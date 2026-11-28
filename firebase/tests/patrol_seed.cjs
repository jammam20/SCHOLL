// Patrol E2E seed — Jammam Track, phase 7.
//
// Seeds the LOCAL Firebase emulators (never production) with one small
// test school, one driver, one admin, two parents, one bus, one route,
// three students and two scheduled trips (outbound + return), so the
// Patrol tests can run a full trip without touching real data.
//
// Geography mirrors the 27 November live test (Mokattam), but compressed:
// the school pin and all three pickup points sit within ~60 m of each
// other, because Patrol's `--web-geolocation` is a single fixed point for
// the whole browser context — the bus cannot "drive" between stops, so
// boarding (100 m radius) and the completion guard (300 m from school)
// must all pass from that one point. Omar and Sara share one pickup
// point, like the real siblings in the live test.
//
// Run (emulators must already be up, started with --project sharlok-ef2b4):
//   FIRESTORE_EMULATOR_HOST=127.0.0.1:8180 \
//   FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9199 \
//   NODE_PATH=<repo>/functions/node_modules node patrol_seed.cjs [--reset]
// `--reset` deletes the two trips (with their emergencies/inspections/
// events) and recreates them scheduled, so a test run can be repeated
// without restarting the emulators. Everything else is upserted.
//
// Requires firebase-admin, resolved via NODE_PATH from functions/
// (no new dependency — the Admin SDK bypasses security rules, which is
// what a seed needs; the rules themselves are covered by the rules tests).
'use strict';

const admin = require('firebase-admin');

const PROJECT_ID = 'sharlok-ef2b4';
const SCHOOL_ID = 'patrol-school';
// School pin (Mokattam, same as the 27 November test school).
const SCHOOL = { latitude: 30.01946, longitude: 31.30374 };
// Patrol's fixed fake position == the school pin.
const FAKE_POSITION = { latitude: 30.01946, longitude: 31.30374 };

const PASSWORD = 'PatrolTest@1';

const PEOPLE = [
  {
    uid: 'patrol-driver',
    email: 'driver@patrol.test',
    name: 'Patrol Driver',
    role: 'driver',
  },
  {
    uid: 'patrol-admin',
    email: 'admin@patrol.test',
    name: 'Patrol Admin',
    role: 'admin',
  },
  {
    uid: 'patrol-parent-1',
    email: 'parent1@patrol.test',
    name: 'Patrol Parent 1',
    role: 'parent',
  },
  {
    uid: 'patrol-parent-2',
    email: 'parent2@patrol.test',
    name: 'Patrol Parent 2',
    role: 'parent',
  },
];

// Pickup points, all within ~60 m of the school pin (see header).
const STUDENTS = [
  {
    id: 'patrol-omar',
    name: 'Omar',
    parentIds: ['patrol-parent-1'],
    latitude: 30.0196,
    longitude: 31.3039,
  },
  {
    id: 'patrol-sara',
    name: 'Sara',
    parentIds: ['patrol-parent-1'],
    latitude: 30.0196,
    longitude: 31.3039,
  },
  {
    id: 'patrol-youssef',
    name: 'Youssef',
    parentIds: ['patrol-parent-2'],
    latitude: 30.0192,
    longitude: 31.3035,
  },
];

async function ensureUser(person) {
  try {
    await admin.auth().createUser({
      uid: person.uid,
      email: person.email,
      password: PASSWORD,
      displayName: person.name,
    });
    console.log(`auth: created ${person.email}`);
  } catch (error) {
    if (error.code === 'auth/uid-already-exists' ||
        error.code === 'auth/email-already-exists') {
      await admin.auth().updateUser(person.uid, {
        email: person.email,
        password: PASSWORD,
        displayName: person.name,
      });
      console.log(`auth: reused ${person.email}`);
    } else {
      throw error;
    }
  }
}

async function deleteCollection(db, ref) {
  const snap = await ref.listDocuments();
  for (const doc of snap) {
    const subs = await doc.listCollections();
    for (const sub of subs) {
      await deleteCollection(db, sub);
    }
    await doc.delete();
  }
}

async function main() {
  const reset = process.argv.includes('--reset');
  admin.initializeApp({ projectId: PROJECT_ID });
  const db = admin.firestore();

  for (const person of PEOPLE) {
    await ensureUser(person);
    await db.collection('users').doc(person.uid).set({
      schoolId: SCHOOL_ID,
      name: person.name,
      email: person.email,
    });
    await db
      .collection('schools')
      .doc(SCHOOL_ID)
      .collection('members')
      .doc(person.uid)
      .set({
        schoolId: SCHOOL_ID,
        role: person.role,
        status: 'approved',
        isActive: true,
      });
  }

  await db.collection('schools').doc(SCHOOL_ID).set({
    name: 'Patrol Test School',
    code: 'PATROL',
    isActive: true,
    latitude: SCHOOL.latitude,
    longitude: SCHOOL.longitude,
  });

  await db
    .collection('schools')
    .doc(SCHOOL_ID)
    .collection('buses')
    .doc('patrol-bus-1')
    .set({
      schoolId: SCHOOL_ID,
      name: 'Patrol Bus 1',
      plateNumber: 'PATROL-1',
      isActive: true,
      capacity: 14,
    });

  await db
    .collection('schools')
    .doc(SCHOOL_ID)
    .collection('routes')
    .doc('patrol-route-1')
    .set({
      schoolId: SCHOOL_ID,
      name: 'Patrol Route',
      isActive: true,
      deviationToleranceMeters: 400,
    });

  for (const student of STUDENTS) {
    await db
      .collection('schools')
      .doc(SCHOOL_ID)
      .collection('students')
      .doc(student.id)
      .set({
        schoolId: SCHOOL_ID,
        name: student.name,
        isActive: true,
        parentIds: student.parentIds,
        routeId: 'patrol-route-1',
        latitude: student.latitude,
        longitude: student.longitude,
        approved: true,
      });
  }

  const trips = db
    .collection('schools')
    .doc(SCHOOL_ID)
    .collection('trips');
  const now = admin.firestore.Timestamp.now();
  const tripDocs = [
    {
      id: 'patrol-trip-out',
      direction: 'outbound',
    },
    {
      id: 'patrol-trip-back',
      direction: 'return',
    },
  ];
  for (const trip of tripDocs) {
    const ref = trips.doc(trip.id);
    if (reset) {
      for (const sub of ['emergencies', 'inspections', 'events']) {
        await deleteCollection(db, ref.collection(sub));
      }
      await ref.delete();
      console.log(`trips: reset ${trip.id}`);
    }
    await ref.set({
      schoolId: SCHOOL_ID,
      routeId: 'patrol-route-1',
      routeName: 'Patrol Route',
      busId: 'patrol-bus-1',
      busName: 'Patrol Bus 1',
      busPlateNumber: 'PATROL-1',
      driverId: 'patrol-driver',
      driverName: 'Patrol Driver',
      status: 'scheduled',
      direction: trip.direction,
      scheduledAt: now,
      boardedStudents: [],
      droppedOffStudents: [],
    });
    console.log(`trips: seeded ${trip.id} (${trip.direction}, scheduled)`);
  }

  console.log('patrol seed done.');
  console.log(`fake position for --web-geolocation: ${JSON.stringify(FAKE_POSITION)}`);
  console.log('driver login: driver@patrol.test / PatrolTest@1');
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
