module FailHistoryWrite
  def write(path, *args, **kwargs)
    name = File.basename(path.to_s)

    if name == ".ruby_history.json" || name.start_with?(".ruby_history.json.tmp-")
      super(path, "incomplete")
      raise IOError, "Simulated interrupted history write"
    end
    
    super
  end
end
File.singleton_class.prepend(FailHistoryWrite)