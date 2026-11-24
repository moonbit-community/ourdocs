///|
extern "js" fn comment_relative_time(
  value : String,
  locale : String,
  just_now : String,
) -> String =
  #|(value, locale, justNow) => {
  #|  const timestamp = Date.parse(value);
  #|  if (!Number.isFinite(timestamp)) return value;
  #|  const elapsed = Math.max(0, (Date.now() - timestamp) / 60000);
  #|  if (elapsed < 1) return justNow;
  #|  const units = [
  #|    ['year', 525600], ['month', 43200], ['day', 1440], ['hour', 60], ['minute', 1],
  #|  ];
  #|  const [unit, minutes] = units.find(([, minutes]) => elapsed >= minutes);
  #|  return new Intl.RelativeTimeFormat(locale).format(-Math.floor(elapsed / minutes), unit);
  #|}

///|
extern "js" fn comment_absolute_time(value : String, locale : String) -> String =
  #|(value, locale) => {
  #|  const date = new Date(value);
  #|  if (!Number.isFinite(date.getTime())) return value;
  #|  const zone = window[Symbol.for('ourdocs.timezone')];
  #|  return new Intl.DateTimeFormat(locale, {
  #|    dateStyle: 'medium',
  #|    timeStyle: 'long',
  #|    timeZone: zone && zone !== 'system' ? zone : undefined,
  #|  }).format(date);
  #|}
