// Resolve the guest-only Dart string fragments for browser fixtures without Flutter.
const fs = require('node:fs');
const source = fs.readFileSync('lib/core/network/browser_guest_audio.dart', 'utf8');
function hydrateAudio(html) {
  return html.replace(/\$browserGuestAudio(Control|Style|Script)|'''\s*\+\s*browserGuestAudio(Control|Style|Script)\s*\+\s*r'''/g,
    (_, inline, raw) => source.match(new RegExp(`const browserGuestAudio${inline || raw} = r?'''([\\s\\S]*?)''';`))[1]);
}
module.exports = {hydrateAudio};
if (require.main === module) process.stdout.write(hydrateAudio(fs.readFileSync(0,'utf8')));
