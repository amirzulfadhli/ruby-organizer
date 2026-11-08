require "fileutils"

module FailLink
  def link(*args)
    raise Errno::EACCES, "Simulated permission denied"
  end
end

File.singleton_class.prepend(FailLink)