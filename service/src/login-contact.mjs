import { parsePhoneNumberFromString } from 'libphonenumber-js/min';

// Use the selected sales country for national input. Never silently send
// a code to another country or let alternate formatting bypass the cooldown.
export function loginContact(body, country) {
  if (!body || typeof body !== 'object') return null;
  if (body.phone === undefined) {
    const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email) || email.length > 254) return null;
    return {email};
  }
  if (body.email !== undefined || typeof body.phone !== 'string' || body.phone.length > 40) return null;
  const input = body.phone.trim().replace(/^00/, '+');
  if (!/^\+?[\d ()-]+$/.test(input)) return null;
  const number = parsePhoneNumberFromString(input, {defaultCountry:country, extract:false});
  if (!number || number.country !== country || !number.isValid()) return null;
  return {phone:number.nationalNumber, countryCode:number.countryCallingCode};
}

export function sendLoginCode(client, contact) {
  return contact.phone
    ? client.requestSmsCode(contact.phone,contact.countryCode)
    : client.requestEmailCode(contact.email);
}

// Challenges issued by older Workers have only an email field.
export function verifyLoginCode(client, pending, code) {
  return pending.phone
    ? client.loginWithSmsCode(pending.phone,code,pending.countryCode)
    : client.loginWithEmailCode(pending.email,code);
}
