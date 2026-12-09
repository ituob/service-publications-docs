# frozen_string_literal: true

require 'spec_helper'
require 'open3'
require 'ituob/legacy/text_cleanup'

RSpec.describe Ituob::Legacy::TextCleanup do
  [0x81, 0x8D, 0x8F, 0x90, 0x9D].each do |codepoint|
    it format('replaces undefined CP1252 byte %02X with U+FFFD', codepoint) do
      expect(described_class.clean(codepoint.chr(Encoding::UTF_8))).to eq("\uFFFD")
    end
  end

  {
    "\uF02D" => '−', "\uF06D" => 'μ', "\uF0A3" => '≤', "\uF0AE" => '→',
    "\uF0B0" => '°', "\uF0B1" => '±', "\uF0B3" => '≥', "\uF0B4" => '×',
    "\uF0B7" => '•', "\uF0B8" => '÷', "\uF0D7" => '⋅'
  }.each do |encoded, decoded|
    it format('maps Word Symbol U+%<codepoint>04X to %<glyph>s', codepoint: encoded.ord, glyph: decoded) do
      expect(described_class.clean(encoded)).to eq(decoded)
    end
  end

  it 'removes soft hyphens within words' do
    expect(described_class.clean("tele\u00ADcommunications")).to eq('telecommunications')
  end

  it 'preserves unlisted private-use characters and prose NBSP' do
    text = "\uF041\u00A0\uF0FF"
    expect(described_class.clean(text)).to eq(text)
  end

  it 'preserves clean UTF-8' do
    text = '  Optus’ réseau — São Paulo,  Αθήνα  '
    expect(described_class.clean(text)).to eq(text)
  end
end

RSpec.describe Ituob::Legacy::TextCleanup, 'non-UTF-8 input' do
  [
    "caf\xC3\xA9".b,
    "caf\xE9".dup.force_encoding(Encoding::Windows_1252),
    'café'.encode(Encoding::UTF_16LE),
    'plain text'.encode(Encoding::US_ASCII)
  ].each do |text|
    it "converts #{text.encoding.name} to UTF-8" do
      original = text.dup

      cleaned = described_class.clean(text)
      expect(cleaned).to eq(text.b.ascii_only? ? 'plain text' : 'café')
      expect(cleaned.encoding).to eq(Encoding::UTF_8)
      expect(text.bytes).to eq(original.bytes)
      expect(text.encoding).to eq(original.encoding)
    end
  end

  ["a\xFF", "\xFF".b, "\x81".dup.force_encoding(Encoding::Windows_1252)].each do |text|
    it "names #{text.encoding.name} when conversion fails" do
      expect { described_class.clean(text) }
        .to raise_error(ArgumentError, "invalid encoding (#{text.encoding.name})")
    end
  end
end

RSpec.describe Ituob::Legacy::TextCleanup, 'loading' do
  it 'autoloads from the gem entry point' do
    script = "require 'ituob'; Ituob::Legacy::TextCleanup"
    lib = File.expand_path('../../../lib', __dir__)
    _, stderr, status = Open3.capture3(RbConfig.ruby, "-I#{lib}", '-e', script)

    expect(status).to be_success, stderr
  end
end
