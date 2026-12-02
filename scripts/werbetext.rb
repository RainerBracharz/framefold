# Werbetext (promotionalText) der iPhone-Versionen ändern, ohne neue Version.
# Apple erlaubt das jederzeit, auch für Versionen im Store und in der Prüfung.
#   ruby scripts/werbetext.rb show
#   ruby scripts/werbetext.rb set     setzt die Texte aus fastlane/metadata/<sprache>/promotional_text.txt
#                                     für SPRACHEN auf allen iPhone-Versionen im Store und in der Prüfung
require "openssl"
require "base64"
require "json"
require "net/http"
require "uri"

KEY_ID    = "RYCY6P77D7"
ISSUER_ID = "2035739a-efc7-450c-8f2f-61f211394113"
APP_ID    = "6801045603"
KEY_PATH  = File.expand_path("~/.appstoreconnect/AuthKey_#{KEY_ID}.p8")
abort("Schlüssel fehlt: #{KEY_PATH}") unless File.exist?(KEY_PATH)
SPRACHEN  = %w[en-US en-GB de-DE].freeze
STATES    = %w[READY_FOR_SALE WAITING_FOR_REVIEW IN_REVIEW PREPARE_FOR_SUBMISSION].freeze
META      = File.expand_path("../fastlane/metadata", __dir__)

def b64(data) = Base64.urlsafe_encode64(data).delete("=")

def token
  header  = { alg: "ES256", kid: KEY_ID, typ: "JWT" }
  now     = Time.now.to_i
  payload = { iss: ISSUER_ID, iat: now, exp: now + 1200, aud: "appstoreconnect-v1" }
  input   = "#{b64(JSON.dump(header))}.#{b64(JSON.dump(payload))}"
  key = OpenSSL::PKey::EC.new(File.read(KEY_PATH))
  der = key.dsa_sign_asn1(OpenSSL::Digest::SHA256.digest(input))
  r, s = OpenSSL::ASN1.decode(der).value.map { |v| v.value.to_s(2).rjust(32, "\x00") }
  "#{input}.#{b64(r + s)}"
end

def api(method, path, body = nil)
  uri = URI("https://api.appstoreconnect.apple.com#{path}")
  req = Net::HTTP.const_get(method.capitalize).new(uri)
  req["Authorization"] = "Bearer #{token}"
  req["Content-Type"] = "application/json"
  req.body = JSON.dump(body) if body
  res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.request(req) }
  abort("#{method} #{path}: #{res.code} #{res.body}") unless res.code.start_with?("2")
  res.body.to_s.empty? ? {} : JSON.parse(res.body)
end

versions = api("GET", "/v1/apps/#{APP_ID}/appStoreVersions?filter[platform]=IOS&limit=10")["data"]
           .select { |v| STATES.include?(v.dig("attributes", "appStoreState")) }
abort("Keine passende iPhone-Version gefunden") if versions.empty?

versions.each do |v|
  a = v["attributes"]
  puts "== iPhone #{a['versionString']} (#{a['appStoreState']})"
  locs = api("GET", "/v1/appStoreVersions/#{v['id']}/appStoreVersionLocalizations?limit=50")["data"]
  locs.select { |l| SPRACHEN.include?(l.dig("attributes", "locale")) }.each do |l|
    loc = l.dig("attributes", "locale")
    if ARGV.first == "set"
      text = File.read(File.join(META, loc, "promotional_text.txt"), encoding: "UTF-8").strip
      abort("#{loc}: #{text.length} Zeichen, erlaubt sind 170") if text.length > 170
      api("PATCH", "/v1/appStoreVersionLocalizations/#{l['id']}",
          { data: { type: "appStoreVersionLocalizations", id: l["id"], attributes: { promotionalText: text } } })
      puts "  #{loc}: gesetzt (#{text.length} Zeichen)"
    else
      puts "  #{loc}: #{l.dig('attributes', 'promotionalText')}"
    end
  end
end
