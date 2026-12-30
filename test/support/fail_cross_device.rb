module FailCrossDevice
  def link(*args)
    raise Errno::EXDEV, "Simulated cross device link failure"
  end
end

File.singleton_class.prepend(FailCrossDevice)