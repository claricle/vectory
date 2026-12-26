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


# Install a vectored exception handler so the faulting RIP/registers and the
# thread's TLS vector at fault time are printed before Ruby's crash report.
def install_veh
  dump = Fiddle::Closure::BlockCaller.new(Fiddle::TYPE_LONG, [Fiddle::TYPE_VOIDP]) do |eptr|
    begin
      rec = u64(eptr)
      ctx = u64(eptr + 8)
      code = u32(rec)
      addr = u64(rec + 0x10)
      nparams = u32(rec + 0x18)
      info0 = u64(rec + 0x20)
      info1 = u64(rec + 0x28)
      $stderr.puts "VEH: code=0x#{code.to_s(16)} addr=0x#{addr.to_s(16)} " \
                   "nparams=#{nparams} info0=#{info0} info1=0x#{info1.to_s(16)}"
      regs = []
      { "Rax" => 0x78, "Rcx" => 0x80, "Rdx" => 0x88, "Rbx" => 0x90,
        "Rsp" => 0x98, "Rbp" => 0xa0, "Rsi" => 0xa8, "Rdi" => 0xb0,
        "R8" => 0xb8, "R9" => 0xc0, "R10" => 0xc8, "R11" => 0xd0,
        "R12" => 0xd8, "R13" => 0xe0, "R14" => 0xe8, "R15" => 0xf0,
        "Rip" => 0xf8 }.each do |nm, off|
        regs << "#{nm}=0x#{u64(ctx + off).to_s(16)}"
      end
      $stderr.puts "VEH: #{regs.join(' ')}"
      teb = current_teb
      vec = u64(teb + 0x58)
      base = GMH.call("#{ENV.fetch("EIKOGRAM_SVG_NATIVE_LIB")}\0".encode("UTF-16LE")).to_i
      idx = u32(base + Integer(ENV.fetch("TLS_INDEX_RVA", "0x9550fc"), 16))
      $stderr.puts "VEH: teb=0x#{teb.to_s(16)} tls_vector=0x#{vec.to_s(16)} " \
                   "base=0x#{base.to_s(16)} tls_index=#{idx}"
      if vec != 0
        (0..12).each do |i|
          val = u64(vec + i * 8)
          $stderr.puts "VEH:   slot[#{i}]=0x#{val.to_s(16)}#{i == idx ? "  <-- this module" : ""}"
        end
      end
      rsp = u64(ctx + 0x98)
      st = (0...24).map { |i| "0x#{u64(rsp + i * 8).to_s(16)}" }
      $stderr.puts "VEH: stack: #{st.join(' ')}"
    rescue => e
      $stderr.puts "VEH error: #{e.class}: #{e.message}"
    end
    0 # EXCEPTION_CONTINUE_SEARCH
  end
  add = Fiddle::Function.new(K32["AddVectoredExceptionHandler"],
                             [Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP)
  add.call(1, dump)
  dump
end

VEH_KEEPALIVE = install_veh

dylib = ENV.fetch("EIKOGRAM_SVG_NATIVE_LIB")
tls_index_rva = Integer(ENV.fetch("TLS_INDEX_RVA", "0x9550fc"), 16)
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
