# frozen_string_literal: true

# Scratch diagnostic for eikogram/eikogram-svg-ruby#207: dump the calling
# thread's static-TLS state after loading the vendored claricle_ffi.dll the
# way Fiddle does (LoadLibraryW via Fiddle::Handle.new).
#
# Usage: ruby probe_tls.rb <claricle_ffi.dll> [<tls_index_rva>]
require "fiddle"

$stdout.sync = true

dll = ARGV.fetch(0)
tls_index_rva = Integer(ARGV[1] || "0x9550fc", 16)

def rd(addr, n)
  Fiddle::Pointer.new(addr)[0, n]
end

def u64(addr)
  rd(addr, 8).unpack1("Q")
end

def u32(addr)
  rd(addr, 4).unpack1("L")
end

ntdll = Fiddle::Handle.new("ntdll.dll")
k32 = Fiddle::Handle.new("kernel32.dll")

# x64 ntdll does not export NtCurrentTeb; ask the kernel for the current
# thread's TEB via NtQueryInformationThread(ThreadBasicInformation).
def current_teb(ntdll, k32)
  query = Fiddle::Function.new(
    ntdll["NtQueryInformationThread"],
    [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP,
     Fiddle::TYPE_ULONG, Fiddle::TYPE_VOIDP],
    Fiddle::TYPE_INT,
  )
  thread = Fiddle::Function.new(k32["GetCurrentThread"], [], Fiddle::TYPE_VOIDP).call
  buf = Fiddle::Pointer.malloc(0x30, Fiddle::RUBY_FREE)
  status = query.call(thread, 0, buf, 0x30, 0)
  raise "NtQueryInformationThread => #{status}" unless status.zero?
  buf[8, 8].unpack1("Q")
end

teb = current_teb(ntdll, k32)

puts "teb               = 0x#{teb.to_s(16)}"
puts "TLS vector before = 0x#{u64(teb + 0x58).to_s(16)}"

Fiddle::Handle.new(dll, Fiddle::RTLD_NOW)

k32 = Fiddle::Handle.new("kernel32.dll")
gmh = Fiddle::Function.new(k32["GetModuleHandleW"], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP)
base = gmh.call("#{dll}\0".encode("UTF-16LE"))
puts "module base       = 0x#{base.to_s(16)}"

tls_index = u32(base + tls_index_rva)
puts "_tls_index        = #{tls_index}"

vec = u64(teb + 0x58)
puts "TLS vector after  = 0x#{vec.to_s(16)}"
unless vec.zero?
  (0..7).each do |i|
    slot = u64(vec + i * 8)
    extra = slot.zero? ? "" : "  bytes=#{rd(slot, 16).unpack1("H*")}"
    puts format("  slot[%d] = 0x%x%s", i, slot, extra)
  end
end
