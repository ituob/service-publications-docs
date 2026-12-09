# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'ituob/legacy'
require 'tmpdir'
require 'yaml'

RSpec.describe Ituob::Legacy::AmendmentAdapter do # rubocop:disable Metrics/BlockLength
  def changes(text, issue_number)
    document = Ituob::SourceDocuments::Document.new(paragraphs: [text], tables: [])
    described_class.changes(document, issue_number: issue_number)
  end

  def write_patches(root, patches)
    catalog = Ituob::Catalogs::Registers
    patches.each_with_index do |patch, index|
      register = catalog.each_entry.find { |entry| entry.register_id == patch.fetch('register') }
      changes_dir = File.join(root, register.seed_path, 'changes')
      FileUtils.mkdir_p(changes_dir)
      File.write(File.join(changes_dir, "#{index}.yaml"), YAML.dump(patch))
    end
  end

  def verify_schema(patches)
    Dir.mktmpdir('legacy-patches') do |root|
      datasets = FileUtils.mkdir_p(File.join(root, 'datasets')).first
      FileUtils.cp(File.expand_path('../../../../datasets/schema-change.yaml', __dir__), datasets)
      write_patches(root, patches)
      result = Ituob::Verifiers::ChangeSchemaVerifier.new(datasets_root: datasets).verify
      expect(result).to have_attributes(errors: [], stats: { valid: patches.size })
    end
  end

  let(:patches) do
    changes(<<~TEXT, 600)
      P 3-4 Exampleland LIR
      | Country or area | Company name and address | IIN |
      | Exampleland | Example Telecom | 89 99 01 |
      | Exampleland | Example Telecom | 89 99 02 |

      List No. 12
      Exampleland ADD
      | ISPC | Signalling point name | Operator |
      | 2-100-1 | Town Centre | Example Operator |
    TEXT
  end

  it 'builds one patch per amendment block and validates both changes' do
    expect(patches.map { |patch| patch.values_at('register', 'type') }).to eq(
      [%w[E118_IIN LIR], %w[Q708_ISPC ADD]]
    )
    e118, ispc = patches.map { |patch| patch.fetch('data') }
    expect(e118.fetch('position')).to eq('P 3-4')
    expect(e118.fetch('entries')).to eq(
      %w[01 02].map do |suffix|
        {
          'country_or_area' => { 'en' => 'Exampleland' },
          'company_name' => 'Example Telecom',
          'issue_id_number' => "89 99 #{suffix}"
        }
      end
    )
    expect(ispc.fetch('position')).to eq('List No. 12')
    expect(ispc.fetch('entries')).to eq([{
                                          'ipsc' => '2-100-1',
                                          'country' => { 'en' => 'Exampleland' },
                                          'signal_point_name' => 'Town Centre',
                                          'signal_point_operator' => 'Example Operator'
                                        }])
    verify_schema(patches)
  end

  ['Annex to ITU OB No. 597.  Amendments follow.', "Annex to ITU OB No. 597.\tAmendments follow."].each do |prose|
    it "accepts prose spacing and an aligned action heading (#{prose.inspect})" do
      result = changes(<<~TEXT, 600)
        #{prose}
        List No. 23
        Lithuania  ADD
        ISPC  Signalling point name  Operator
        2-236-5  NMT-450  COMLIET
        Note.  See also the list.
      TEXT

      expect(result.size).to eq(1)
      expect(result.first).to include('type' => 'ADD', 'identifier' => { 'code' => '2-236-5' })
    end
  end

  it 'keeps a wrapped company address in the preceding E.118 entry' do
    result = changes(<<~TEXT, 600)
      P 3-4 Australia LIR
      | Country or area | Company name and address | IIN |
      | Australia | Optus Communications | 89 61 12 |
      |           | 101 Miller Street    |          |
    TEXT

    expect(result.first.dig('data', 'entries')).to eq([{
                                                        'country_or_area' => { 'en' => 'Australia' },
                                                        'company_name' => 'Optus Communications',
                                                        'company_address' => ['101 Miller Street'],
                                                        'issue_id_number' => '89 61 12'
                                                      }])
  end

  it 'reads the trailing action after an uppercase country qualifier' do
    result = changes(<<~TEXT, 600)
      List No. 23
      CONGO (DEM. REP. OF) ADD
      | ISPC | Signalling point name | Operator |
      | 2-236-5 | Example Point | Example Operator |
    TEXT

    expect(result.first.fetch('type')).to eq('ADD')
    expect(result.first.dig('data', 'entries', 0, 'country', 'en')).to eq('CONGO (DEM. REP. OF)')
  end

  it 'reports that structured tables cannot be matched to their headings' do
    rows = [
      ['ISPC', 'Signalling point name', 'Operator'],
      ['2-236-5', 'NMT-450', 'COMLIET']
    ].map { |cells| Ituob::SourceDocuments::Row.new(cells: cells) }
    document = Ituob::SourceDocuments::Document.new(
      paragraphs: ["List No. 23\nLithuania ADD"],
      tables: [Ituob::SourceDocuments::Table.new(rows: rows)],
      conversion: :soffice
    )

    expect { described_class.changes(document, issue_number: 600) }
      .to raise_error(ArgumentError, /Structured tables.*heading order/)
  end

  it 'reproduces the two independently transcribed № 597 patches' do
    fixtures = File.expand_path('../../fixtures/legacy', __dir__)
    excerpt = File.join(fixtures, 'ob597_antiword.txt')
    pending 'Waiting for the lane runner to commit the № 597 antiword excerpt' unless File.file?(excerpt)

    patches = changes(File.read(excerpt, encoding: 'UTF-8'), 597)
    expected = %w[ob597_e118_lir.yaml ob597_ispc_add.yaml].map do |name|
      YAML.safe_load_file(File.join(fixtures, name))
    end
    expect(patches).to contain_exactly(*expected)
    verify_schema(patches)
  end
end
