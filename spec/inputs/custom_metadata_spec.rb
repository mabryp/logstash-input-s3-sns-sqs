# encoding: utf-8
require "logstash/devutils/rspec/spec_helper"
require "logstash/inputs/sqs/poller"
require "logstash/inputs/s3snssqs/log_processor"
require "logstash/event"
require "json"
require "concurrent"
require "logger"

describe "custom metadata extraction and decoration" do
  let(:logger) { Logger.new(IO::NULL) }
  let(:stop_semaphore) { Concurrent::AtomicBoolean.new(false) }

  def build_poller(client_options = {})
    sqs_client = double("sqs_client")
    allow(Aws::SQS::Client).to receive(:new).and_return(sqs_client)
    allow(sqs_client).to receive(:get_queue_url).and_return(double(queue_url: "https://sqs.example/queue"))
    allow(Aws::SQS::QueuePoller).to receive(:new).and_return(double("queue_poller"))

    defaults = {
      sqs_queue: "test-queue",
      from_sns: true,
      max_processing_time: 8000,
      sqs_delete_on_failure: true,
      include_custom_metadata: true,
      custom_metadata_source_key: "custom",
      custom_metadata_size_cap: 4096
    }
    SqsPoller.new(logger, stop_semaphore, {}, defaults.merge(client_options), {})
  end

  describe SqsPoller, "#extract_custom_metadata" do
    it "returns nil when include_custom_metadata is false" do
      poller = build_poller(include_custom_metadata: false)
      payload = { "Records" => [], "custom" => { "env" => "prod" } }
      expect(poller.extract_custom_metadata(payload)).to be_nil
    end

    it "extracts a sibling object next to Records" do
      poller = build_poller
      custom = { "env" => "prod", "request_id" => "abc" }
      payload = { "Records" => [], "custom" => custom }
      expect(poller.extract_custom_metadata(payload)).to eq(custom)
    end

    it "returns nil when the source key is missing" do
      poller = build_poller
      expect(poller.extract_custom_metadata("Records" => [])).to be_nil
    end

    it "skips and returns nil when serialized size exceeds the cap" do
      poller = build_poller(custom_metadata_size_cap: 20)
      payload = { "Records" => [], "custom" => { "blob" => "x" * 100 } }
      expect(poller.extract_custom_metadata(payload)).to be_nil
    end

    it "honors a non-default source key" do
      poller = build_poller(custom_metadata_source_key: "lambda")
      custom = { "k" => "v" }
      payload = { "Records" => [], "lambda" => custom }
      expect(poller.extract_custom_metadata(payload)).to eq(custom)
    end
  end

  describe "LogProcessor#decorate_event custom metadata" do
    let(:host) do
      Class.new do
        include LogProcessor
        attr_accessor :logger, :include_custom_metadata, :custom_metadata_field

        def initialize(logger)
          @logger = logger
          @include_custom_metadata = true
          @custom_metadata_field = "[@metadata][s3][custom]"
        end

        def decorate(event)
          # no-op for unit test (skip LogStash::Inputs::Base decorate)
        end

        def get_object_folder(_key)
          ""
        end
      end.new(logger)
    end

    it "attaches custom metadata under the configured field" do
      event = LogStash::Event.new("message" => "hello")
      custom = { "env" => "prod" }
      host.send(:decorate_event, event, {}, nil, "logs/a.json", "bucket", {}, custom)
      expect(event.get("[@metadata][s3][custom]")).to eq(custom)
      expect(event.get("[@metadata][s3][object_key]")).to eq("logs/a.json")
      expect(event.get("[@metadata][s3][bucket_name]")).to eq("bucket")
    end

    it "does not attach when include_custom_metadata is false" do
      host.include_custom_metadata = false
      event = LogStash::Event.new("message" => "hello")
      host.send(:decorate_event, event, {}, nil, "logs/a.json", "bucket", {}, { "env" => "prod" })
      expect(event.get("[@metadata][s3][custom]")).to be_nil
    end

    it "does not attach when custom metadata is nil" do
      event = LogStash::Event.new("message" => "hello")
      host.send(:decorate_event, event, {}, nil, "logs/a.json", "bucket", {}, nil)
      expect(event.get("[@metadata][s3][custom]")).to be_nil
    end
  end
end
