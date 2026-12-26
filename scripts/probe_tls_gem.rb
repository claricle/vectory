# Scratch diagnostic for eikogram/eikogram-svg-ruby#207: run the exact smoke
# sequence through the installed gem, printing the thread's TLS state at each
# step (after the gem loads the engine, after the roundtrip, before the
# pipeline).
require "fiddle"

$stdout.sync = true

def rd(addr, n)
  Fiddle::Pointer.new(addr)[0, n]
end

def u64(addr)
  rd(addr, 8).unpack1("Q")
end

def u32(addr)
  rd(addr, 4).unpack1("L")
end

NTDLL = Fiddle::Handle.new("ntdll.dll")
K32 = Fiddle::Handle.new("kernel32.dll")
GMH = Fiddle::Function.new(K32["GetModuleHandleW"], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP)

def current_teb
  query = Fiddle::Function.new(
    NTDLL["NtQueryInformationThread"],
    [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP,
     Fiddle::TYPE_ULONG, Fiddle::TYPE_VOIDP],
    Fiddle::TYPE_INT,
  )
  thread = Fiddle::Function.new(K32["GetCurrentThread"], [], Fiddle::TYPE_VOIDP).call
  buf = Fiddle::Pointer.malloc(0x30, Fiddle::RUBY_FREE)
  status = query.call(thread, 0, buf, 0x30, 0)
  raise "NtQueryInformationThread => #{status}" unless status.zero?
  buf[8, 8].unpack1("Q")
end

TEB = current_teb

def tls_state(label, dll, tls_index_rva)
  base = GMH.call("#{dll}\0".encode("UTF-16LE")).to_i
  idx = base.zero? ? -1 : u32(base + tls_index_rva)
  vec = u64(TEB + 0x58)
  slot = (vec.zero? || idx.negative?) ? 0 : u64(vec + idx * 8)
  puts "[#{label}] base=0x#{base.to_s(16)} tls_index=#{idx} tls_vector=0x#{vec.to_s(16)} " \
       "slot=0x#{slot.to_s(16)}"
  if slot != 0
    puts "           block=#{rd(slot, 0xb8).unpack1("H*")}"
  end
end

dylib = ENV.fetch("EIKOGRAM_SVG_NATIVE_LIB")
tls_index_rva = 0x9550fc
tls_state("before require", dylib, tls_index_rva)

require "eikogram/svg"
tls_state("after require", dylib, tls_index_rva)

content = File.read("spec/fixtures/svg_transform/pipeline_inputs/selected.svg")

native_bytes = Eikogram::Svg::Runtime.roundtrip(content, profile: :ruby_xml).to_s.b
puts "roundtrip bytes=#{native_bytes.bytesize}"
tls_state("after roundtrip", dylib, tls_index_rva)

steps = [
  { "name" => "disambiguate", "index" => 1, "duplicate_ids" => { "drawing" => 2, "paint" => 2 } },
  { "name" => "suffix_classes", "index" => 1 },
  { "name" => "bind_namespaces",
    "namespaces" => { "bind" => { "link" => "http://www.w3.org/1999/xlink" },
                      "unbind" => %w[xlink unused],
                      "remap" => { "http://www.w3.org/1999/xlink" => "link" } } },
]

ENV["EIKOGRAM_SVG_RUNTIME"] = "native"
tls_state("before pipeline", dylib, tls_index_rva)
out = Eikogram::Svg::Runtime.pipeline(content, steps: steps)
puts "pipeline bytes=#{out.bytesize}"
tls_state("after pipeline", dylib, tls_index_rva)
