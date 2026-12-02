// Parses a duration typed by a person. Returns milliseconds (whole seconds), 0 for empty input, or NaN.
//
//   "25" / "2.5"                 bare number = minutes
//   "1:30" / "1:02:03"           m:ss / h:mm:ss
//   "1h30m", "25 min", "90 sec"  number + unit, spaced or not
//   "1 hour and 30 minutes"      parts joined by spaces, commas or "and"
//   "1h30", "2m30"               a trailing bare number is the next smaller unit
//   "an hour", "minute"          a / an / a bare unit = 1
//   "half an hour", "a quarter of an hour", "an hour and a half", "2 and a half hours"
//
// Units go from larger to smaller and each appears at most once.

const UNITS = {
  h: 3600, hr: 3600, hrs: 3600, hour: 3600, hours: 3600,
  m: 60, min: 60, mins: 60, minute: 60, minutes: 60,
  s: 1, sec: 1, secs: 1, second: 1, seconds: 1,
};
const SMALLER = { 3600: 60, 60: 1 };

export function parseDuration(text) {
  const s = text.trim().toLowerCase();
  if (!s) return 0;
  if (/^\d+(\.\d+)?$/.test(s)) return Math.round(parseFloat(s) * 60) * 1000;
  const compact = s.replace(/\s+/g, '');
  if (/^\d+(:\d{1,2}){1,2}$/.test(compact)) {
    return compact.split(':').reduce((total, part) => total * 60 + Number(part), 0) * 1000;
  }

  const tokens = s.match(/\d+(?:\.\d+)?|\.\d+|[a-z]+|\S/g);
  let i = 0;
  const peek = (offset = 0) => tokens[i + offset];
  const isNumber = (t) => t !== undefined && /^[\d.]/.test(t);
  const isUnit = (t) => t !== undefined && Object.hasOwn(UNITS, t);
  const andAHalf = () => peek() === 'and' && peek(1) === 'a' && peek(2) === 'half';

  let total = 0;
  let lastUnit = Infinity;

  while (i < tokens.length) {
    // Separators between parts, never before the first one.
    if (lastUnit !== Infinity) {
      let separated = false;
      while (peek() === ',' || peek() === 'and') {
        i++;
        separated = true;
      }
      if (separated && i === tokens.length) return NaN; // trailing "and" / ","
    }

    // Quantity
    let amount;
    let bareNumber = false;
    if (isNumber(peek())) {
      amount = parseFloat(tokens[i++]);
      if (andAHalf()) { // "2 and a half hours"
        i += 3;
        amount += 0.5;
      } else {
        bareNumber = true;
      }
    } else {
      if (peek() === 'a' || peek() === 'an') {
        i++;
        amount = 1;
      }
      if (peek() === 'half' || peek() === 'quarter') {
        amount = tokens[i++] === 'half' ? 0.5 : 0.25;
        if (peek() === 'of') i++;
        if (peek() === 'a' || peek() === 'an') i++;
      }
      amount ??= 1; // a bare unit, e.g. "hour"
    }

    // Unit
    let unit;
    if (isUnit(peek())) {
      unit = UNITS[tokens[i++]];
      bareNumber = false;
    } else if (bareNumber && i === tokens.length && SMALLER[lastUnit]) {
      unit = SMALLER[lastUnit];
    } else {
      return NaN;
    }
    if (unit >= lastUnit) return NaN;
    lastUnit = unit;

    // "an hour and a half", unless it starts a new part such as "and a half minute".
    if (andAHalf() && !isUnit(peek(3))) {
      i += 3;
      amount += 0.5;
    }
    total += amount * unit;
  }

  return Math.round(total) * 1000;
}
