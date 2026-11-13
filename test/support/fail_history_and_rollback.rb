module FailHistoryAndRollback
  def write(path, *args, **kwargs)
    if File.basename(path.to_s).start_with?(".ruby_history.json.tmp-")
      raise IOError, "Simulated history write failure"
    end

    super
  end

  def link(existing_path, new_path)
    if File.basename(existing_path.to_s) == "report.pdf" &&
       File.basename(File.dirname(existing_path.to_s)) == "Documents"

       raise Errno::EACCES, "Simulated rollback failure"
    end

    super
  end
end

File.singleton_class.prepend(FailHistoryAndRollback)