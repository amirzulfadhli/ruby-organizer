module FailUnlink
  def unlink(*args)
    raise Errno::EACCES, "Simulated unlink permission denied"
  end
end

File.singleton_class.prepend(FailUnlink)