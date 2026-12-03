import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseDuration } from './duration.js';

// Input -> expected seconds.
const accepted = {
  'empty': { '': 0, '   ': 0 },
  'bare number = minutes': { '25': 1500, '2.5': 150 },
  'colon': { '1:30': 90, '1:02:03': 3723, ' 1 : 30 ': 90 },
  'number + unit': {
    '25m': 1500, '25 min': 1500, '25minutes': 1500, '90 sec': 90, '1.5 hours': 5400, '.5h': 1800, '1 HR 5 MINS': 3900,
  },
  'several parts': { '1h30m': 5400, '1h 30m': 5400, '1 hour 30 minutes': 5400, '2m 10s': 130 },
  'connectors': {
    '1 hour and 30 minutes': 5400, '1h, 15m': 4500, '1 hr, 5 min and 3 sec': 3903, '1h, and 2m': 3720,
  },
  'trailing bare number = next smaller unit': { '1h30': 5400, '2m30': 150, '1 hour 15': 4500, 'hour30': 5400 },
  'a / an / bare unit = 1': { 'an hour': 3600, 'a minute': 60, 'hour': 3600, 'a second': 1 },
  'half / quarter': {
    'half an hour': 1800, 'half a minute': 30, 'a quarter of an hour': 900, 'quarter hour': 900, 'a half hour': 1800,
  },
  'and a half': {
    'an hour and a half': 5400, '1 hour and a half': 5400, '2 and a half hours': 9000, '1 and a half minutes': 90,
    '1 hour and a minute': 3660, '1 hour and a half minute': 3630,
  },
};

const rejected = [
  '30m 1h', '1h 2h', '1s30', '1/2 hour', '½h', '-5', '5 days', 'a', 'and', '1h and', ', 1h', '2 5', 'hello', '1:2:3:4',
];

for (const [group, cases] of Object.entries(accepted)) {
  test(group, () => {
    for (const [input, seconds] of Object.entries(cases)) {
      assert.equal(parseDuration(input), seconds * 1000, JSON.stringify(input));
    }
  });
}

test('rejects unreadable input', () => {
  for (const input of rejected) assert.ok(Number.isNaN(parseDuration(input)), JSON.stringify(input));
});
