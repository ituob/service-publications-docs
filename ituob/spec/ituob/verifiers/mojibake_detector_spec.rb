# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'ituob/verifiers/mojibake_detector'

RSpec.describe Ituob::Verifiers::MojibakeDetector do
  it 'autoloads from the gem entry point' do
    script = "require 'ituob'; Ituob::Verifiers::MojibakeDetector"
    lib = File.expand_path('../../../lib', __dir__)
    _, stderr, status = Open3.capture3(RbConfig.ruby, "-I#{lib}", '-e', script)

    expect(status).to be_success, stderr
  end

  it 'reports double-decoded punctuation and C1 controls at their nested paths' do
    patch = { 'data' => ['Optusâ€™', { 'name' => "Optus\u0092" }] }
    result = described_class.new(patch: patch).verify

    expect(result).not_to be_passed
    expect(result.errors).to contain_exactly(
      "$[\"data\"][0]: possible mojibake #{'â€™'.dump}",
      "$[\"data\"][1][\"name\"]: possible mojibake #{"\u0092".dump}"
    )
  end

  it 'reports replacement characters in string keys' do
    result = described_class.new(patch: { "\uFFFD" => true }).verify

    expect(result.errors).to contain_exactly("$ (key): possible mojibake #{"\uFFFD".dump}")
  end

  it 'passes clean text including accents, punctuation, and NBSP' do
    patch = { 'data' => ["Optus’ réseau — São Paulo, Ângela\u00A0Silva", 'Αθήνα', nil, 42] }
    expect(described_class.new(patch: patch).verify).to be_passed
  end
end

RSpec.describe Ituob::Verifiers::MojibakeDetector, 'clean typography' do
  [
    '„Fuß“', 'Gruß…', 'BÖ° x', 'PERÚ’s operators', '“café…”', '«ÉTÉ»',
    'PERÚ–CHILE', 'ÉTÉ—', 'Ø–',
    '‘café’…', '“café”—then', 'é’’',
    '2×±3', '×²', 'Ö©', 'É¹', 'Ç‘', 'Ü‘'
  ].each do |text|
    it "accepts #{text}" do
      expect(described_class.new(patch: { 'text' => text }).verify.errors).to be_empty
    end
  end
end

RSpec.describe Ituob::Verifiers::MojibakeDetector, 'NBSP in patch text' do
  ["RÉSUMÉ\u00A0: ok", "Ö\u00A0x", "Ä\u00A0"].each do |text|
    it "accepts an accented capital before NBSP in #{text.dump}" do
      expect(described_class.new(patch: text).verify.errors).to be_empty
    end
  end

  { 'NBSP' => "Â\u00A0", 'à' => "Ã\u00A0" }.each do |original, misread|
    it "reports a misread #{original}" do
      result = described_class.new(patch: misread).verify

      expect(result.errors).to contain_exactly("$: possible mojibake #{misread.dump}")
    end
  end

  it 'still detects a misread accent and a longer sequence containing NBSP' do
    result = described_class.new(patch: "cafÃ© â€\u00A0").verify

    expect(result.errors).to contain_exactly(
      "$: possible mojibake #{'Ã©'.dump}",
      "$: possible mojibake #{"â€\u00A0".dump}"
    )
  end
end

RSpec.describe Ituob::Verifiers::MojibakeDetector, 'invalid UTF-8' do
  it 'reports invalid UTF-8 and continues checking the patch' do
    patch = { 'data' => ["bad\xFF", 'Optusâ€™'] }
    result = described_class.new(patch: patch).verify

    expect(result.errors).to contain_exactly(
      '$["data"][0]: invalid encoding (UTF-8)',
      "$[\"data\"][1]: possible mojibake #{'â€™'.dump}"
    )
  end
end

RSpec.describe Ituob::Verifiers::MojibakeDetector, 'non-UTF-8 input' do
  [
    "caf\xC3\xA9".b,
    "caf\xE9".dup.force_encoding(Encoding::Windows_1252),
    'café'.encode(Encoding::UTF_16LE),
    'plain text'.encode(Encoding::US_ASCII)
  ].each do |text|
    it "accepts #{text.encoding.name} values and continues checking the patch" do
      original = text.dup
      result = described_class.new(patch: { 'data' => [text, 'Optusâ€™'] }).verify

      expect(result).not_to be_passed
      expect(result.errors).to contain_exactly(
        "$[\"data\"][1]: possible mojibake #{'â€™'.dump}"
      )
      expect(text.bytes).to eq(original.bytes)
      expect(text.encoding).to eq(original.encoding)
    end

    it "accepts #{text.encoding.name} keys and still checks their values" do
      result = described_class.new(patch: { text => 'Optusâ€™' }).verify

      expect(result.errors).to contain_exactly(
        "$[#{text.inspect}]: possible mojibake #{'â€™'.dump}"
      )
    end
  end
end

RSpec.describe Ituob::Verifiers::MojibakeDetector, 'encoding conversion' do
  it 'detects mojibake after transcoding a labelled string' do
    text = 'Optusâ€™'.encode(Encoding::UTF_16LE)

    expect(described_class.new(patch: text).verify.errors)
      .to contain_exactly("$: possible mojibake #{'â€™'.dump}")
  end

  ["\xFF".b, "\x81".dup.force_encoding(Encoding::Windows_1252)].each do |text|
    it "reports #{text.encoding.name} when conversion fails" do
      expect(described_class.new(patch: text).verify.errors)
        .to contain_exactly("$: invalid encoding (#{text.encoding.name})")
    end
  end
end

RSpec.describe Ituob::Verifiers::MojibakeDetector, 'CP1252 round trip' do
  ['œ', '…'].each do |source|
    it "detects a misread #{source}" do
      misread = source.dup.force_encoding(Encoding::Windows_1252).encode(Encoding::UTF_8)

      expect(described_class.new(patch: misread).verify.errors)
        .to contain_exactly("$: possible mojibake #{misread.dump}")
    end
  end

  it 'accepts text when the full candidate cannot decode as UTF-8' do
    expect(described_class.new(patch: 'Ã©©').verify.errors).to be_empty
  end
end
