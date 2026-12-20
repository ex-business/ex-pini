# encoding: UTF-8
require 'json'
require 'open3'
require 'digest'
require 'fileutils'
require 'tempfile'

# 每批独立锁和固定基线。所有 Git 写入仅针对脱离分支的工作树和本地对象，不切换用户分支。
class ParallelTrees
  def initialize(source, batch)
    @source = File.realpath(source)
    raise '需要普通 Git 根目录' unless File.directory?("#{@source}/.git") &&
      !File.symlink?("#{@source}/.git") && git(@source,'rev-parse','--show-toplevel') == @source
    @batch = batch
    @store = File.join(Dir.home,'.codex','worktrees',"pini-#{Digest::SHA256.hexdigest(@source + ':' + batch)}")
    FileUtils.mkdir_p(@store, mode: 0700)
    raise '工作树存储路径不可信' unless File.realpath(@store) == @store && File.owned?(@store)
    @index = "#{@store}/batch.json"
  end

  def git(dir, *args)
    out, err, status = Open3.capture3('git','-c','core.hooksPath=/dev/null','-c','commit.gpgSign=false',
                                    '-c','rerere.enabled=false','-C',dir,*args)
    raise "Git 操作失败 #{args.first}：#{err.scrub[0,240]}" unless status.success?
    out.strip
  end

  def save
    tmp = Tempfile.new('state',@store)
    tmp.write(JSON.generate(@data))
    tmp.flush
    tmp.fsync
    tmp.close
    File.rename(tmp.path,@index)
  end

  def clean(dir)
    raise '目录含未保存修改，未覆盖文件' unless git(dir,'status','--porcelain','--untracked-files=all').empty?
  end

  def directory(name, commit, existing=false)
    raise '无效版本' unless commit.match?(/\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/)
    raise '无效工作树标识' unless name.match?(/\A[a-f0-9-]+\z|\A(?:version|merge)-[a-f0-9-]+\z/)
    path = File.join(@store,name)
    unless File.exist?(path)
      raise '原工作树已丢失，无法继续' if existing
      git(@source,'worktree' ,'add','--detach','--',path,commit)
    end
    raise '工作树目录身份变化' unless File.realpath(path)==path &&
      git(path,'rev-parse','--show-toplevel') == path &&
      File.realpath(git(path,'rev-parse','--path-format=absolute','--git-common-dir')) == "#{@source}/.git" &&
      git(path,'rev-parse','--abbrev-ref','HEAD') == 'HEAD'
    path
  end

  # 终审核对原登记的版本、来源和实际检出目录，避免把后来切换的 HEAD 当作交付。
  def verify(id,oid)
    row = @data['tasks'].fetch(id)
    raise '原交付版本不可核对' unless row['state']==2 && row['commit']==oid
    name = row['mode']=='read' ? id : "version-#{oid}"
    path = directory(name,oid,true)
    clean(path)
    raise '原交付版本不可核对' unless git(path,'rev-parse','HEAD')==oid
    # 验证员工读的是独立副本，交给用户的组合目录也必须仍然是同一干净版本。
    if row['mode']=='read' && @data['tasks'].values.any? { |t| t['mode']=='write' && t['commit']==oid }
      candidate = directory("version-#{oid}",oid,true)
      clean(candidate)
      raise '原交付版本不可核对' unless git(candidate,'rev-parse','HEAD')==oid
    end
    {'commit'=>oid}
  end

  def prepare(id,mode,parents)
    row = @data['tasks'][id]
    if row
      raise '任务上下文变化' unless row['mode']==mode && row['parents']==parents
      raise '任务路径变化' unless directory(id,row['base'],true)==row['path']
      if @data['pin']
        clean(row['path'])
        raise '原交付版本不可核对' unless git(row['path'],'rev-parse','HEAD')==@data['pin']
      end
      return row
    end
    # 同一层从相同提交派生，下游任务只能看到已成功汇总的版本。
    parents.each { |key| raise '上游版本尚未就绪' unless @data['tasks'].dig(key,'state')==2 }
    base = parents.empty? ? @data['base'] : @data['head']
    # 容量受限时，同组第二名员工可能在第一份成果汇总后才获派。沿用同组写任务的起点，
    # 防止把同级员工刚写入的内容误当成共同上游。只读复核仍读取最新组合版本。
    if mode=='write' && !parents.empty?
      sibling = @data['tasks'].values.find { |t| t['mode']=='write' && t['parents']==parents }
      base = sibling.fetch('base') if sibling
    end
    path = directory(id,base)
    clean(path)
    raise '工作树基线变化' unless git(path,'rev-parse','HEAD') == base
    @data['tasks'][id] = {'state'=>1,'base'=>base,'path'=>path,'mode'=>mode,'parents'=>parents}
  end

  def publish(row,commit)
    path = directory("version-#{commit}",commit)
    clean(path)
    raise '汇总目录版本已变化' unless git(path,'rev-parse','HEAD')==commit
    @data['order']=@data.fetch('order',0)+1
    row['order']=@data['order']
    @data['head']=commit
    @data['candidate']=path
    row.merge!('state'=>2,'commit'=>commit,'candidate'=>path)
  end

  def collect(id,resolve)
    row = @data['tasks'].fetch(id)
    return row if row['state']==2
    src = directory(id,row['base'],true)
    raise '任务路径变化' unless row['path']==src
    if row['mode']=='read'
      clean(src)
      raise '只读任务修改了版本' unless git(src,'rev-parse','HEAD')==row['base']
      return row.merge!('state'=>2,'commit'=>row['base'])
    end
    # 冲突解决只接受用户在独立冲突目录中完成的双亲合并，不接受任意外部提交。
    if row['state']==3
      return row unless resolve
      raise '冲突目录变化' unless row['resolution']=="merge-#{id}-#{row['left']}-#{row['right']}"
      path = directory(row['resolution'],row['left'],true)
      clean(path)
      raise '请先解决冲突并提交合并结果' unless git(path,'show','-s','--format=%P','HEAD')=="#{row['left']} #{row['right']}"
      right = git(path,'rev-parse','HEAD')
    else
      raise '未找到冲突' if resolve
      git(src,'merge-base','--is-ancestor',row['base'],'HEAD')
      # 使用临时索引保存未提交的实现，不改变员工自己的暂存区，忽略 Git 已排除的文件。
      right = snapshot(src)
    end
    left = @data['head']
    return publish(row,right) if left==row['base'] || (resolve && left==row['left'])
    return publish(row,left) if right==row['base'] || right==left
    name = "merge-#{id}-#{left}-#{right}"
    path = directory(name,left)
    begin
      clean(path)
      raise '合并目录已改变' unless git(path,'rev-parse','HEAD') == left
      git(path,'merge','--no-ff','--no-commit',right)
    rescue RuntimeError
      raise if git(path,'ls-files','-u').empty?
      raise unless git(path,'rev-parse','MERGE_HEAD')==right
      return row.merge!('state'=>3,'left'=>left,'right'=>right,'resolution'=>name,'conflict'=>path)
    end
    tree = git(path,'write-tree')
    publish(row,git(path,'commit-tree',tree,'-p',left,'-p',right,'-m','汇总独立任务'))
  end

  def snapshot(path)
    head = git(path,'rev-parse','HEAD')
    raise '任务工作树仍有未解决冲突' unless git(path,'ls-files','-u').empty?
    ENV['GIT_INDEX_FILE']="#{@store}/index-#{Process.pid}"
    git(path,'read-tree',head)
    git(path,'add','-A','--','.')
    tree = git(path,'write-tree')
    tree==git(path,'rev-parse','HEAD^{tree}') ? head : git(path,'commit-tree',tree,'-p',head,'-m','保存员工任务快照')
  ensure
    ENV.delete('GIT_INDEX_FILE')
  end

  def run(action,id,mode,parents)
    pin = mode if action=='prepare-pinned'
    action,mode = 'prepare','read' if pin
    File.open("#{@store}/lock",'a') do |lock|
      lock.flock(File::LOCK_EX)
      if File.file?(@index)
        @data=JSON.parse(File.read(@index))
      else
        raise '批次不存在' unless action=='prepare'
        # 只读补验从不可变对象直接检出，用户分支即使已有新提交也不会被读作基线。
        clean(@source) unless pin
        head=git(@source,'rev-parse','--verify',"#{pin || 'HEAD'}^{commit}")
        raise '原交付版本不可核对' if pin && pin!=head
        @data={'source'=>@source,'batch'=>@batch,'head'=>head,'base'=>head,'tasks'=>{}}
        @data['pin']=pin if pin
        save
      end
      raise '批次身份不符' unless @data['source']==@source && @data['batch']==@batch
      return @data if action=='status'
      return verify(id,mode) if action=='verify'
      if action=='prepare' && (@data['pin']!=pin || (pin && (@data['base']!=pin || !parents.empty?)))
        raise '原交付版本不可核对'
      end
      before = JSON.generate(@data)
      result = action=='prepare' ? prepare(id,mode,parents) : collect(id,action=='resolve')
      save unless before==JSON.generate(@data)
      result.merge('manifest'=>@index,'stamp'=>(File.mtime(@index).to_r*1000).floor)
    end
  end
end

begin
  ENV.delete_if { |k,_| k.start_with?('GIT_') }
  ENV.update('GIT_TERMINAL_PROMPT'=>'0','GIT_AUTHOR_NAME'=>'Pini Agent','GIT_AUTHOR_EMAIL'=>'pini@localhost',
             'GIT_COMMITTER_NAME'=>'Pini Agent','GIT_COMMITTER_EMAIL'=>'pini@localhost')
  action,source,batch,id,mode,*parents=ARGV
  if action=='enable'
    path=File.realpath(source)
    raise '需要普通 Git 根目录' unless File.directory?("#{path}/.git") && !File.symlink?("#{path}/.git")
    File.open("#{path}/.git/pini-parallel-v1",File::WRONLY|File::CREAT|File::EXCL,0600){|f| f.write(path)}
    puts JSON.generate('source'=>path,'enabled'=>1)
    exit
  end
  raise '用法：parallel prepare|collect|status|resolve 仓库 批次 [任务] [write|read] [上游任务...]' unless
    %w[prepare prepare-pinned verify collect status resolve].include?(action) &&
    (!%w[prepare-pinned verify].include?(action) || (parents.empty? && mode && mode.match?(/\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/))) && (action=='status' || id) &&
    (action!='prepare' || %w[write read].include?(mode)) &&
    [batch,id,*parents].compact.all? { |v| v.match?(/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/) }
  puts JSON.generate(ParallelTrees.new(source,batch).run(action,id,mode,parents))
rescue StandardError => e
  puts JSON.generate('error'=>e.message.scrub[0,380])
  exit 1
end
