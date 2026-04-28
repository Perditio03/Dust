param(
    [string]$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Read-Utf8([string]$Path) {
    return [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
}

function Write-Utf8([string]$Path, [string]$Content) {
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $encoding)
}

function Clean-Text([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ""
    }
    $clean = $Text -replace "<br>", "`n"
    $clean = $clean -replace "</?b>", ""
    $clean = $clean -replace "&nbsp;", " "
    return $clean.Trim()
}

function Split-EffectItems([string]$Text) {
    $items = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $items
    }

    $normalized = $Text.Trim() -replace "`r", ""
    $normalized = $normalized -replace "`n", " "
    foreach ($marker in @("①", "②", "③", "④", "⑤", "⑥")) {
        $normalized = $normalized -replace [regex]::Escape($marker), "`n$marker"
    }

    $parts = $normalized -split "(?<=[。；])\s*|`n"
    foreach ($part in $parts) {
        $item = $part.Trim()
        if ($item) {
            $items.Add($item)
        }
    }
    return $items
}

function Parse-Skill([string]$Text) {
    $clean = Clean-Text $Text
    if (-not $clean) {
        return $null
    }

    $name = ""
    $rest = $clean
    if ($clean -match "^\[(.+?)\]") {
        $name = $Matches[1]
        $rest = $clean.Substring($Matches[0].Length).Trim()
    }

    $pattern = "(启动|持续|触发|激活|充能|必杀):"
    $matches = [regex]::Matches($rest, $pattern)
    $clauses = New-Object System.Collections.Generic.List[object]

    if ($matches.Count -eq 0) {
        $clauses.Add([PSCustomObject]@{
            Name = $name
            Type = "未分类"
            Body = $rest
        })
    } else {
        for ($i = 0; $i -lt $matches.Count; $i++) {
            $start = $matches[$i].Index + $matches[$i].Length
            $end = if ($i + 1 -lt $matches.Count) { $matches[$i + 1].Index } else { $rest.Length }
            $body = $rest.Substring($start, $end - $start).Trim()
            $clauses.Add([PSCustomObject]@{
                Name = $name
                Type = $matches[$i].Groups[1].Value
                Body = $body
            })
        }
    }

    return [PSCustomObject]@{
        Name = $name
        Raw = $clean
        Clauses = $clauses
    }
}

function Split-Arrow([string]$Body) {
    $index = $Body.IndexOf("→")
    if ($index -lt 0) {
        return [PSCustomObject]@{
            Pre = ""
            Post = $Body.Trim()
        }
    }

    $pre = $Body.Substring(0, $index).Trim()
    $post = $Body.Substring($index + 1).Trim()
    return [PSCustomObject]@{
        Pre = $pre.TrimEnd("。", " ")
        Post = $post
    }
}

function Unique-Join([System.Collections.Generic.List[string]]$Items) {
    return (($Items | Where-Object { $_ } | Select-Object -Unique) -join "；")
}

function Get-TriggerTiming([string]$Body) {
    if ($Body -match "回合开始时") { return "turn_start（回合开始）" }
    if ($Body -match "补充.*少于或等于3个|补充.*后") { return "supply_after（补充后）" }
    if ($Body -match "重掷能力骰阶段结束时") { return "reroll_end（重掷结束）" }
    if ($Body -match "重掷能力骰后") { return "reroll_after（单次重掷后）" }
    if ($Body -match "自己的回合中通过攻击骰造成伤害后") { return "damage_after（实体攻击骰伤害后，仅自己回合）" }
    if ($Body -match "使用攻击骰造成伤害后") { return "damage_after（实体攻击骰伤害后，仅自己回合）" }
    if ($Body -match "攻击造成伤害后") { return "damage_after（攻击伤害后）" }
    if ($Body -match "受到来自对方的真实伤害时") { return "true_damage_before（真实伤害前的取消窗口）" }
    if ($Body -match "将要受到来自对方攻击的伤害|将要受到对方攻击的伤害") { return "damage_before（攻击伤害前）" }
    if ($Body -match "将要受到来自对方的伤害") { return "damage_before（伤害前）" }
    if ($Body -match "攻击被抵挡后|攻击骰被防御骰抵挡后") { return "attack_blocked（实体攻击骰被抵挡后，仅自己回合）" }
    if ($Body -match "使用1个攻击骰前") { return "attack_declare（实体攻击骰宣言前，仅自己回合）" }
    if ($Body -match "使用1个攻击骰并结算完所有效果后") { return "攻击结算收尾：damage_after 或 attack_blocked 分支之后（实体攻击骰，仅自己回合）" }
    if ($Body -match "对方使用1个攻击骰后") { return "attack_created（对方实体攻击骰已生成，仅对方回合）" }
    if ($Body -match "使用1个攻击骰后") { return "attack_created / damage_after（实体攻击骰，仅自己回合，按上下文区分）" }
    if ($Body -match "使用1个防御骰或攻击骰后") { return "attack_created（攻击骰）/ defense_check（防御骰）" }
    if ($Body -match "通过技能消耗能力骰后") { return "skill_cost_paid（技能支付后）" }
    if ($Body -match "第一次受到伤害后|受到伤害后") { return "damage_after（受伤后）" }
    if ($Body -match "主要阶段结束时") { return "main_phase_end（主要阶段结束）" }
    if ($Body -match "回合结束时") { return "turn_end（回合结束）" }
    return "按触发条件定向挂接；禁止无条件自动结算"
}

function Get-TriggerTurnScope([string]$Body) {
    if ($Body -match "自己的回合中") {
        return "仅自己回合；原文已明确写出。"
    }
    if ($Body -match "对方使用1个攻击骰后") {
        return "仅对方回合；因为这里监听的是对方使用实体攻击骰。"
    }
    if ($Body -match "你使用攻击骰造成伤害后|你使用的攻击骰被防御骰抵挡后|你使用的攻击骰被抵挡后|使用1个攻击骰前|使用1个攻击骰后|使用1个攻击骰并结算完所有效果后") {
        return "仅自己回合；因为实体攻击骰只能在自己的主要阶段被使用。"
    }
    return ""
}

function Get-ContinuousTiming([string]$Body) {
    $items = New-Object System.Collections.Generic.List[string]
    $items.Add("continuous（持续生效）")
    if ($Body -match "视为任意种类的1个能力骰使用或消耗，其点数视为5") {
        $items.Add("attack_declare（攻击前替代确认）")
        $items.Add("defense_check（防御前替代确认）")
        $items.Add("dust_rise_activate / dust_rise_charge（尘起支付前替代确认）")
        $items.Add("skill_declare / skill_cost_paid（技能使用或消耗前替代确认）")
    }
    if ($Body -match "回合开始时") { $items.Add("turn_start（回合开始附加检查）") }
    if ($Body -match "补充阶段") { $items.Add("supply_before / supply_after（补充阶段规则替代）") }
    if ($Body -match "重掷阶段|重掷能力骰阶段") { $items.Add("reroll_start / reroll_after / reroll_end（重掷阶段规则替代）") }
    if ($Body -match "主要阶段开始时") { $items.Add("main_phase_start（主要阶段开始附加检查）") }
    if ($Body -match "主要阶段结束时") { $items.Add("main_phase_end（主要阶段结束附加检查）") }
    if ($Body -match "回合结束时") { $items.Add("turn_end（回合结束附加检查）") }
    if ($Body -match "攻击被抵挡时") { $items.Add("attack_blocked（被抵挡时附加规则）") }
    if ($Body -match "造成伤害后|受到伤害后") { $items.Add("damage_after（伤害后附加检查）") }
    return (Unique-Join $items)
}

function Get-SubjectConstraint([string]$Body) {
    $items = New-Object System.Collections.Generic.List[string]
    if ($Body -match "你|你的") {
        $items.Add("'你/你的'始终指该神器所属玩家，也就是本效果的控制者；不能因为当前是对方回合就改指当前回合玩家。")
    }
    if ($Body -match "对方") {
        $items.Add("'对方'始终指该神器所属玩家当前的对手；不能改指其它角色或触发来源之外的对象。")
    }
    if ($Body -match "任意玩家") {
        $items.Add("只有原文明确写'任意玩家'时，目标选择才允许在双方之间展开。")
    }
    if ($Body -match "自己") {
        $items.Add("'自己'与'你'同义，仍只指该神器所属玩家。")
    }
    return Unique-Join $items
}

function Is-TrueSwordBody([string]$Body) {
    return $Body -match "视为任意种类的1个能力骰使用或消耗，其点数视为5"
}

function Get-CapConstraint([string]$Type, [string]$Body, [string]$Data, [int]$Column) {
    $items = New-Object System.Collections.Generic.List[string]

    if ($Type -eq "充能" -and $Column -eq 3 -and $Data -match "充能:(\d+)") {
        $chargeCap = [int]$Matches[1]
        $items.Add("第三列充能达到 $chargeCap 层后，不得再把这张神器作为充能目标；若玩家尝试继续充能，必须提示已达充能上限，并且本次不消耗用于尘起的冥想骰。")
    }

    if ($Body -match "最高叠加至(\d+)层") {
        $stackCap = [int]$Matches[1]
        $items.Add("若当前计数已达到 $stackCap 层，则本能力本次不可继续支付任何能力骰；必须提示已达上限。若本次选择的支付数量会使计数超过 $stackCap 层，则该选择不合法，不能消耗骰子，必须提示玩家重选。")
    }

    return Unique-Join $items
}

function Get-PhaseAndTiming([string]$Type, [string]$Body, [int]$Column) {
    switch ($Type) {
        "启动" {
            return [PSCustomObject]@{
                Phase = "自己的主要阶段；该侧已激活；该启动式本回合尚未发动。"
                Timing = "skill_declare（宣言） -> skill_cost_paid（支付后）"
                After = "若文本写'本回合中/结束前'，则在 turn_end 统一清理。"
            }
        }
        "激活" {
            return [PSCustomObject]@{
                Phase = "自己的尘起阶段；本次尘起行动把激活标记放到或切换到该侧。"
                Timing = "dust_rise_activate（尘起-激活/切换）"
                After = "若文本带有回合内状态，则在 turn_end 或指定窗口清理。"
            }
        }
        "充能" {
            return [PSCustomObject]@{
                Phase = "自己的尘起阶段；第三列未满充能时才能被选择为充能目标，并在成功完成本次充能后结算。"
                Timing = "dust_rise_charge（尘起-充能）"
                After = "若文本生成额外尘起行动，必须在当前尘起阶段插入，不能直接结束尘起阶段。"
            }
        }
        "必杀" {
            return [PSCustomObject]@{
                Phase = "自己的主要阶段；第三列已完成充能；该玩家本局尚未使用过此必杀。"
                Timing = "ultimate_declare（必杀宣言）"
                After = "若文本要求结束主要阶段、移除骰子或关闭持续式效果，则在对应收尾时点执行。"
            }
        }
        "持续" {
            $continuousPhase = "该侧处于激活状态时自动生效；无主动宣言。"
            if ($Column -eq 3) {
                $continuousPhase = "第三列已完全充能并进入激活状态后，持续效果才会自动生效；未完全充能前不得生效。"
            }
            if (Is-TrueSwordBody $Body) {
                $trueSwordPhase = "该侧处于激活状态时自动生效；在你将要使用或消耗能力骰的窗口插入替代确认。弹窗至少覆盖攻击宣言前、防御判定前、尘起阶段支付冥想骰前，以及任何技能或效果要求你使用/消耗能力骰之前。"
                if ($Column -eq 3) {
                    $trueSwordPhase = "第三列已完全充能并进入激活状态后，才可在你将要使用或消耗能力骰的窗口插入替代确认。弹窗至少覆盖攻击宣言前、防御判定前、尘起阶段支付冥想骰前，以及任何技能或效果要求你使用/消耗能力骰之前。"
                }
                return [PSCustomObject]@{
                    Phase = $trueSwordPhase
                    Timing = Get-ContinuousTiming $Body
                    After = "本替代只覆盖当前这一枚被视为的能力骰；结算完成后，被选作素材的2个骰子按本次用途一并视为已被使用或消耗。若同一流程还存在新的使用/消耗需求位，则必须重新弹窗，并允许再次启用真实之剑。"
                }
            }
            return [PSCustomObject]@{
                Phase = $continuousPhase
                Timing = Get-ContinuousTiming $Body
                After = "离开激活状态、失效或到达清理窗口时移除对应持续修正。"
            }
        }
        "触发" {
            $split = Split-Arrow $Body
            $conditionText = if ($split.Pre) { $split.Pre } else { $Body }
            $turnScope = Get-TriggerTurnScope $Body
            $phaseText = "监听条件满足后进入触发窗口。条件文本：$conditionText"
            if ($turnScope) {
                $phaseText += "。$turnScope"
            }
            return [PSCustomObject]@{
                Phase = $phaseText
                Timing = Get-TriggerTiming $Body
                After = "若为'你可以'，必须先给玩家确认；若写有次数上限，需要按回合或整局记录。"
            }
        }
        default {
            return [PSCustomObject]@{
                Phase = "待补充"
                Timing = "待补充"
                After = "待补充"
            }
        }
    }
}

function Get-PlayerInputs([string]$Type, [string]$Body) {
    $items = New-Object System.Collections.Generic.List[string]

    if (Is-TrueSwordBody $Body) {
        $items.Add("是否启用真实之剑")
        $items.Add("选择2个作为素材的能力骰")
        $items.Add("选择将其视为何种能力骰")
        $items.Add("确认按1个5点能力骰结算")
        return Unique-Join $items
    }

    if ($Type -in @("启动", "激活", "充能", "必杀")) {
        $items.Add("发动确认")
    } elseif ($Type -eq "触发" -and $Body -match "你可以") {
        $items.Add("是否触发确认")
    }

    if ($Body -match "消耗") { $items.Add("选择要消耗的能力骰") }
    if ($Body -match "使用1个任意能力骰|使用1个攻击骰|使用1个防御骰|使用1个冥想骰") { $items.Add("选择要使用的能力骰") }
    if ($Body -match "弃置对方|弃置你的|选择.*能力骰|任意玩家的1个能力骰|最多\d+个能力骰|围点的能力骰|宣称1个能力骰类型|你的1个能力骰|对方的1个攻击骰|对方的1个防御骰|对方的1个能力骰|自己或对方的1个能力骰|该攻击骰|该防御骰") { $items.Add("选择目标能力骰") }
    if ($Body -match "任意玩家") { $items.Add("选择玩家") }
    if ($Body -match "移动至.*区域|另一个区域|对应的区域|对应点数的区域|宣称类型的区域") { $items.Add("选择区域") }
    if ($Body -match "从以下两项中选择|选择1项执行|可以重复选择同一项") { $items.Add("选择分支") }
    if ($Body -match "指定的任意点数|改为你指定的任意点数") { $items.Add("选择点数") }
    if ($Body -match "重掷") { $items.Add("选择要重掷的能力骰") }
    if ($Body -match "顺时针或逆时针") { $items.Add("选择方向") }
    if (($Body -match "\bX\b|X点|X个|下降X点") -and ($Body -notmatch "X为")) { $items.Add("声明 X 的取值") }

    $joined = Unique-Join $items
    if (-not $joined) {
        if ($Type -eq "持续") {
            return "无主动输入；仅在监听窗口自动刷新或结算。"
        }
        return "无额外选择；按文本直接结算。"
    }
    return $joined
}

function Get-PostNotes([string]$Body) {
    $items = New-Object System.Collections.Generic.List[string]
    if ($Body -match "本回合结束前|本回合中|直到本回合结束前") { $items.Add("涉及'本回合中/结束前'的效果，在 turn_end 统一清理。") }
    if ($Body -match "直到你的下个尘起阶段") { $items.Add("持续到你的下个尘起阶段开始前，不得在当前尘起阶段提前清理。") }
    if ($Body -match "立即结束你的主要阶段") { $items.Add("结算完成后立即跳到 main_phase_end。") }
    if ($Body -match "再次进行1次需要正常使用冥想骰的.?尘起行动|额外.?尘起行动") { $items.Add("必须在当前尘起阶段插入新的尘起行动窗口；若文本写明需要正常使用冥想骰，则仍需玩家选择并支付冥想骰。") }
    if ($Body -match "插入一个你的重掷能力骰阶段") { $items.Add("在对方 reroll_end 后，立刻插入你的 reroll_start -> reroll_end。") }
    if ($Body -match "视为以|虚拟攻击") { $items.Add("这是技能发起的攻击；享受'攻击'类修正，但不触发限定'使用攻击骰/实体攻击骰'的效果。") }
    if ($Body -match "不可抵挡") { $items.Add("不可抵挡只禁止防御骰抵挡；仍可被取消或受其它攻击相关效果影响。") }
    if ($Body -match "取消") { $items.Add("被取消的行为仍视为已经使用过对应能力骰。") }
    if ($Body -match "伤害改为一半") { $items.Add("同类减半效果不叠加；需要先计算伤害加成，再应用减半。") }
    if ($Body -match "持续式.*失效") { $items.Add("失效期间忽略双方持续式对速度、意志、伤害和规则替代的影响。") }
    if ($Body -match "顺时针或逆时针") { $items.Add("方向由发动方选择一次，随后对六个区域同步执行。") }
    if ($Body -match "围点") { $items.Add("'围点'需要在实现前给出明确合法集合判定，本文件先保留原词。") }
    return Unique-Join $items
}

function Add-StepLines(
    [System.Collections.Generic.List[string]]$Lines,
    [string]$Type,
    [string]$Body,
    [string]$PlayerInput,
    [string]$CapConstraint
) {
    $split = Split-Arrow $Body
    $effectText = if ($split.Post) { $split.Post } else { $Body }
    $effects = Split-EffectItems $effectText
    $stepIndex = 1

    if (Is-TrueSwordBody $Body) {
        $Lines.Add("$stepIndex. 该侧保持激活时，持续监听你将要使用或消耗能力骰的所有窗口。")
        $stepIndex++
        $Lines.Add("$stepIndex. 当进入攻击宣言前、防御判定前、尘起阶段支付冥想骰前，或任何技能/效果要求你使用或消耗能力骰前时，弹出真实之剑确认框。")
        $stepIndex++
        $Lines.Add("$stepIndex. 玩家先确认本次是否启用真实之剑；若不启用，立即回到原流程，不得自动代选。")
        $stepIndex++
        $Lines.Add("$stepIndex. 若启用，玩家选择任意2个自己的能力骰作为本次替代素材。")
        $stepIndex++
        $Lines.Add("$stepIndex. 玩家选择将这2个骰子视为何种能力骰；若当前窗口只接受特定种类，则这里只能选择当前窗口允许的种类。")
        $stepIndex++
        $Lines.Add("$stepIndex. 将这2个骰子仅在当前这一次结算中视为1个对应种类的5点能力骰，并继续原本的攻击、防御、尘起或技能支付流程。")
        $stepIndex++
        $Lines.Add("$stepIndex. 当前窗口结算结束后，这2个素材骰按本次用途一并视为已被使用或消耗并离场。")
        $stepIndex++
        $Lines.Add("$stepIndex. 若同一次启动、尘起支付、攻击或防御流程里还需要继续使用或消耗下一枚能力骰，则对下一个需求位重新回到弹窗步骤；真实之剑可以再次启用，不设本流程内的单次上限，但不能用同一组已离场的素材骰重复支付。")
        return
    }

    switch ($Type) {
        "启动" { $Lines.Add("$stepIndex. 进入技能宣言窗口，先校验该侧已激活且本回合尚未发动。"); $stepIndex++ }
        "激活" { $Lines.Add("$stepIndex. 在尘起行动把激活标记放到或切换到该侧后，立即进入本效果结算。"); $stepIndex++ }
        "充能" { $Lines.Add("$stepIndex. 进入充能前置校验；只有通过上限校验后，才会真正完成本次充能并进入充能式效果结算。"); $stepIndex++ }
        "必杀" { $Lines.Add("$stepIndex. 进入必杀宣言窗口，先校验已充能完成且本局尚未使用过。"); $stepIndex++ }
        "持续" { $Lines.Add("$stepIndex. 该侧保持激活时持续注册本条效果；进入相关监听窗口时自动检查。"); $stepIndex++ }
        "触发" { $Lines.Add("$stepIndex. 监听触发条件；条件满足后进入触发窗口。"); $stepIndex++ }
    }

    if ($CapConstraint) {
        $Lines.Add("$stepIndex. 先执行上限校验：$CapConstraint")
        $stepIndex++
    }

    if ($PlayerInput -notmatch "^无主动输入") {
        $Lines.Add("$stepIndex. 玩家完成以下输入：$PlayerInput。")
        $stepIndex++
    }

    if ($split.Pre) {
        if ($Type -eq "触发") {
            $Lines.Add("$stepIndex. 触发条件文本：$($split.Pre)。")
        } else {
            $Lines.Add("$stepIndex. 前置/代价文本：$($split.Pre)。")
        }
        $stepIndex++
    }

    if ($effectText -match "弃置对方|对方弃置|弃置任意玩家|弃置该玩家|弃置其余|弃置.*对应数量|弃置.*同等数量") {
        $Lines.Add("$stepIndex. 若此处需要在多个合法弃置目标中选具体骰子，且原文未指定选择者，则由发动方逐个选择本次被弃置的具体骰子；禁止系统自动代选。")
        $stepIndex++
    }

    foreach ($effect in $effects) {
        $Lines.Add("$stepIndex. 依次执行：$effect")
        $stepIndex++
    }

    $postNotes = Get-PostNotes $Body
    if ($postNotes) {
        $Lines.Add("$stepIndex. 收尾备注：$postNotes")
    }
}

function Get-MatrixProfiles([string]$Path) {
    $profiles = @{}
    $current = ""
    $lines = (Read-Utf8 $Path) -split "`r?`n"
    foreach ($line in $lines) {
        if ($line -match "^###\s+(.+?)\s*$") {
            $heading = $Matches[1]
            if ($heading -match "^(?:\d{3}|A\d{2})$") {
                $current = $heading
                if (-not $profiles.ContainsKey($current)) {
                    $profiles[$current] = New-Object System.Collections.Generic.List[object]
                }
            } else {
                $current = ""
            }
            continue
        }

        if (-not $current) {
            continue
        }

        if ($line -match '^- `([^`]+)`: kind=`([^`]+)`; timings=`([^`]+)`; prompt=`([^`]+)`; needs_prompt=`([^`]+)`; notes=`([^`]+)`') {
            $profiles[$current].Add([PSCustomObject]@{
                Slot = $Matches[1]
                Kind = $Matches[2]
                Timings = $Matches[3]
                Prompt = $Matches[4]
                NeedsPrompt = $Matches[5]
                Notes = $Matches[6]
            })
        }
    }
    return $profiles
}

$cardsPath = Join-Path $Root "cards.json"
$matrixPath = Join-Path $Root "docs\artifact_timing_matrix.md"
$outputPath = Join-Path $Root "docs\神器实现规范.md"

$cardsJson = Read-Utf8 $cardsPath | ConvertFrom-Json
$matrixProfiles = Get-MatrixProfiles $matrixPath
$cards = New-Object System.Collections.Generic.List[object]

foreach ($property in $cardsJson.C.PSObject.Properties) {
    $cards.Add([PSCustomObject]@{
        Id = $property.Name
        Group = "C"
        Name = $property.Value.Cname
        Data = $property.Value.CData
        Ability1 = $property.Value.Cabi1
        Ability2 = $property.Value.Cabi2
        Column = [int]$property.Value.column
    })
}

foreach ($property in $cardsJson.A.PSObject.Properties) {
    $cards.Add([PSCustomObject]@{
        Id = "A$($property.Name)"
        Group = "A"
        Name = $property.Value.Aname
        Data = $property.Value.AData
        Ability1 = $property.Value.Aabi1
        Ability2 = $property.Value.Aabi2
        Column = [int]$property.Value.column
    })
}

$sortedCards = $cards | Sort-Object @{
    Expression = {
        if ($_.Id -like "A*") {
            return 1000 + [int]$_.Id.Substring(1)
        }
        return [int]$_.Id
    }
}

$lines = New-Object System.Collections.Generic.List[string]
$today = Get-Date -Format "yyyy-MM-dd"

$lines.Add("# 神器实现规范")
$lines.Add("")
$lines.Add("- 生成日期：$today")
$lines.Add("- 范围：cards.json 中全部 36 C + 8 A 神器；不含传奇与战术。")
$lines.Add("- 数据源优先级：cards.json > docs/reference/rules_text.txt > docs/artifact_timing_matrix.md。")
$lines.Add("- 使用方式：本文件是后续神器实现与验收的审查基线。若本文件与旧代码行为冲突，以本文件为准；若本文件与图鉴原文冲突，以图鉴原文为准。")
$lines.Add("")
$lines.Add("## 统一实现原则")
$lines.Add("")
$lines.Add("- 所有需要玩家决定的动作都必须弹出明确确认或选择，不能自动替玩家决定。")
$lines.Add("- 任何涉及'消耗 / 使用 / 弃置 / 选择 / 指定 / 宣称 / 重掷 / 点数变更 / 区域移动 / 方向选择 / X 值声明'的效果，都必须先校验合法输入，再进入结算。")
$lines.Add("- 凡效果要求弃置对方或任意玩家的具体能力骰，且原文没有另行指定选择者时，默认由该效果的发动方选择要弃置的具体骰子；禁止系统自动代选。若原文明确写明由对方、生命最少的玩家等进行选择，则按原文执行。")
$lines.Add("- 文本主语必须严格执行：'你 / 你的 / 自己'始终指该神器所属玩家；'对方'始终指该玩家的当前对手；只有写明'任意玩家'时，目标才可在双方之间自由选择。禁止把'你'误解成当前回合玩家，也禁止把'对方'误解成任意非己方对象。")
$lines.Add("- 凡触发条件写成'你使用攻击骰……'、'你使用的攻击骰……'、'当你使用1个攻击骰……'这类实体攻击骰表述时，文档中必须显式标明为'仅自己回合可触发'；凡写成'对方使用1个攻击骰……'时，必须显式标明为'仅对方回合可触发'。")
$lines.Add("- 启动式：只能在自己的主要阶段发动；每个启动式每回合最多发动 1 次。")
$lines.Add("- 必杀式：是特殊启动式；只能在自己的主要阶段发动；每名玩家每局对每个必杀最多发动 1 次。")
$lines.Add("- 激活式：只在尘起阶段把激活标记放到或切换到该侧时立即结算。")
$lines.Add("- 充能式：只在第三列被选择为尘起目标并完成充能时结算；这是唯一能在未激活第三列上生效的技能类型。")
$lines.Add("- 触发式：若文本含'你可以'，必须先出现确认提示；若未写'你可以'，则按强制触发处理。")
$lines.Add("- 持续式：前两列只要该侧保持激活，就持续生效并持续监听文本中写明的附加窗口；第三列的持续式只有在完全充能并进入激活状态后才会生效，未充满前不得提前生效。")
$lines.Add("- 除非原文明确允许超出或继续投入，否则一切充能与叠层效果在达到上限后都不得继续在该能力上消耗能力骰；若玩家尝试这样做，系统必须提示已达上限，并且本次不消耗任何骰子。若当前尚未到上限，但本次选择会超过剩余可增长量，则该选择同样不合法，必须提示玩家重选。")
$lines.Add("- 对于把多个骰子临时视为一个骰子的替代型持续效果（例如真实之剑），只要当前流程里再次出现新的'使用/消耗 1 个能力骰'需求位，就必须重新弹窗并允许再次启用；同一次启动、尘起支付、攻击或防御流程中可以多次使用，但每次都要重新选择新的素材骰并单独确认。")
$lines.Add("- 使用 / 消耗 / 弃置 三者都把骰子返还供应堆，但语义不同：使用 不等于 消耗，消耗 不等于 弃置；不能互相替代。")
$lines.Add("- 弃置 默认尽可能执行；消耗 必须能完整支付；若文本写 最多 X 个，本规范暂按'可选 1..X 个，不允许 0 个空发动'解释。")
$lines.Add("- 同种属性修正不叠加，只取最大值；先算增益，再算减半。")
$lines.Add("- 写明'攻击骰 / 使用攻击骰 / 实体骰'的效果，只作用于实体攻击骰；只写'攻击'的效果，同时作用于实体攻击和技能发起的攻击。")
$lines.Add("- 不可抵挡 只禁止防御骰抵挡，不会把攻击改为真实伤害，也不会阻止'取消'等其他交互。")
$lines.Add("- 取消 取消的是效果，不取消'已经使用过这枚骰子'这一事实。")
$lines.Add("- 若文本出现未定义的 X，默认由玩家在合法范围内声明一个大于 0 的整数；若文本已写 X 为...，则按文本计算。")
$lines.Add("")
$lines.Add("## 统一时点词典")
$lines.Add("")
$lines.Add("- turn_start：回合开始")
$lines.Add("- supply_before / supply_after：补充前 / 补充后")
$lines.Add("- reroll_start / reroll_after / reroll_end：重掷开始 / 单次重掷后 / 重掷结束")
$lines.Add("- dust_rise_activate / dust_rise_charge / dust_rise_skip：尘起激活或切换 / 尘起充能 / 尘起跳过")
$lines.Add("- main_phase_start / main_phase_end：主要阶段开始 / 主要阶段结束")
$lines.Add("- skill_declare / skill_cost_paid：启动式宣言 / 启动式支付完成")
$lines.Add("- attack_declare / attack_created：攻击宣言前 / 攻击已生成")
$lines.Add("- defense_check / attack_blocked：可抵挡判定 / 攻击被抵挡后")
$lines.Add("- damage_before / damage_after：伤害前 / 伤害后")
$lines.Add("- true_damage_before：真实伤害前")
$lines.Add("- heal_after：治疗后")
$lines.Add("- turn_end：回合结束")
$lines.Add("- continuous：持续修正或持续监听")
$lines.Add("- ultimate_declare：必杀宣言")
$lines.Add("")
$lines.Add("## 逐卡规范")
$lines.Add("")

foreach ($card in $sortedCards) {
    $lines.Add("## $($card.Id) $($card.Name)")
    $lines.Add("")
    $lines.Add("- 组别：$($card.Group)")
    $lines.Add("- 列位：$($card.Column)")
    $lines.Add("- 图鉴属性：$($card.Data)")

    $profiles = New-Object System.Collections.Generic.List[object]
    if ($matrixProfiles.ContainsKey($card.Id)) {
        foreach ($profileItem in $matrixProfiles[$card.Id]) {
            $profiles.Add($profileItem)
        }
    }
    if ($profiles.Count -gt 0) {
        $lines.Add("- 当前时点注册参考：")
        foreach ($profile in $profiles) {
            $lines.Add("  - slot=$($profile.Slot)；kind=$($profile.Kind)；timings=$($profile.Timings)；prompt=$($profile.Prompt)；needs_prompt=$($profile.NeedsPrompt)；notes=$($profile.Notes)")
        }
    } else {
        $lines.Add("- 当前时点注册参考：无。")
    }

    $skillEntries = New-Object System.Collections.Generic.List[object]
    if ($card.Ability1) {
        $skillEntries.Add([PSCustomObject]@{
            Slot = "技能 1"
            Parsed = Parse-Skill $card.Ability1
        })
    }
    if ($card.Ability2) {
        $parsed = Parse-Skill $card.Ability2
        if ($parsed) {
            $skillEntries.Add([PSCustomObject]@{
                Slot = "技能 2"
                Parsed = $parsed
            })
        }
    }

    foreach ($skillEntry in $skillEntries) {
        $parsed = $skillEntry.Parsed
        $lines.Add("- $($skillEntry.Slot) 原文：$($parsed.Raw -replace "`n", " / ")")
    }
    $lines.Add("")

    foreach ($skillEntry in $skillEntries) {
        $parsed = $skillEntry.Parsed
        foreach ($clause in $parsed.Clauses) {
            $phaseAndTiming = Get-PhaseAndTiming $clause.Type $clause.Body $card.Column
            $playerInput = Get-PlayerInputs $clause.Type $clause.Body
            $subjectConstraint = Get-SubjectConstraint $clause.Body
            $capConstraint = Get-CapConstraint $clause.Type $clause.Body $card.Data $card.Column

            $lines.Add("### [$($clause.Name)] / $($clause.Type)")
            $lines.Add("")
            $lines.Add("- 前阶段与进入时点：$($phaseAndTiming.Phase)")
            $lines.Add("- 时点挂接：$($phaseAndTiming.Timing)")
            if ($subjectConstraint) {
                $lines.Add("- 主语约束：$subjectConstraint")
            }
            if ($capConstraint) {
                $lines.Add("- 上限约束：$capConstraint")
            }
            $lines.Add("- 玩家输入：$playerInput")

            $stepLines = New-Object System.Collections.Generic.List[string]
            Add-StepLines $stepLines $clause.Type $clause.Body $playerInput $capConstraint
            $lines.Add("- 动作顺序：")
            foreach ($stepLine in $stepLines) {
                $lines.Add("  $stepLine")
            }
            $lines.Add("- 后阶段与收尾：$($phaseAndTiming.After)")
            $lines.Add("")
        }
    }
}

$lines.Add("## 待确认项")
$lines.Add("")
$lines.Add("- 最多 X 个 当前按'允许 1..X 个，不允许 0 个空发动'解释；如果你希望允许 0 个空宣言，需要在实现前统一改掉。")
$lines.Add("- 036 无相 的'围点'缺少规则书细化定义，本文件先保留原词，等你审阅后再落到精确合法性判定。")
$lines.Add("- 026 哀歌 的'生命最少的玩家选择你的 1 个能力骰'在生命相同的平局场景下，需要你确认是否由当前回合玩家、神器拥有者，或双方中某一固定方来决定。")
$lines.Add("- 所有'额外尘起行动 / 再次进行 1 次尘起行动'在本文件中都按'插入当前尘起阶段的新行动窗口'处理，尤其包含 003 明镜。")
$lines.Add("")
$lines.Add("## 审查清单")
$lines.Add("")
$lines.Add("- 是否所有 44 张神器都已覆盖。")
$lines.Add("- 是否每条技能都写明了前阶段、时点挂接、玩家输入和动作顺序。")
$lines.Add("- 是否所有需要玩家参与的消耗、选择、目标、点数、方向都已显式写进流程。")
$lines.Add("- 是否把'实体攻击骰'和'技能发起的攻击'区分清楚。")
$lines.Add("- 是否接受 最多 X 个 与 围点 的当前解释。")
$lines.Add("")
$lines.Add("审查通过后，后续实现与修正都应严格对齐本文件。")
$lines.Add("")

$content = ($lines -join "`r`n")
Write-Utf8 $outputPath $content
Write-Host "Generated: $outputPath"
