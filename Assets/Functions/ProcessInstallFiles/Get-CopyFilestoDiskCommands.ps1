function Get-CopyFilestoDiskCommands {
    param (

    )
        
    $Script:Settings.CurrentSubTaskNumber ++
    $Script:Settings.CurrentSubTaskName = "Getting commands for copying Files to Amiga Partitions" 
    
    Write-StartSubTaskMessage

    # Stop here with a clear message when the files prepared for a partition do not fit in it,
    # instead of HST Imager failing with ERROR_DISK_FULL half way through writing the image.
    $SpaceProblems = [System.Collections.Generic.List[string]]::New()
    function Test-FilesFitPartition ($SourcePath, $PartitionName, [int64]$PartitionSizeBytes) {
        if (-not $PartitionSizeBytes -or -not [System.IO.Directory]::Exists($SourcePath)) { return }
        $Needed = [int64]0
        foreach ($Entry in [System.IO.DirectoryInfo]::new($SourcePath).EnumerateFileSystemInfos('*', [System.IO.SearchOption]::AllDirectories)) {
            # file data rounded up to 512 byte blocks, plus about one block of directory/header data per entry
            if ($Entry -is [System.IO.FileInfo]) { $Needed += [math]::Ceiling($Entry.Length / 512) * 512 }
            $Needed += 1024
        }
        $Usable = [int64]($PartitionSizeBytes * 0.95)
        if ($Needed -gt $Usable) {
            $SpaceProblems.Add("Partition $PartitionName is $([math]::Round($PartitionSizeBytes/1MB)) MiB but the files to copy to it need about $([math]::Round($Needed/1MB)) MiB")
        }
    }
    
    $FAT32Partitions = (@($Script:GUICurrentStatus.GPTMBRPartitionsandBoundaries)).Partition.where({$_.PartitionSubType -eq 'FAT32'})

    $MBRNumber = 1

    $FAT32Partitions.ForEach({
        $SourcePath = Join-PathMulti $Script:Settings.InterimAmigaDrives $_.VolumeName -UseFullPath
        Test-FilesFitPartition -SourcePath $SourcePath -PartitionName $_.VolumeName -PartitionSizeBytes $_.PartitionSizeBytes
        $DestinationPath = "$($Script:GUIActions.OutputPath)\MBR\$MBRNumber"
        $HSTDestinationPath = if ($Script:GUIActions.OutputType -eq "Image") { "`"$DestinationPath`"" } else { $DestinationPath }
        #Write-debug "SourcePath is: $SourcePath DestinationPath is: $DestinationPath"
        Write-InformationMessage -Message "Adding commands for copying file(s) to $($_.VolumeName)"
        $Script:GUICurrentStatus.HSTImagerCommandstoProcess.WriteFilestoDisk += [PSCustomObject]@{
            Command = "fs copy `"$SourcePath\`*`" $HSTDestinationPath --makedir TRUE --recursive TRUE --uaemetadata UaeFsDb --force TRUE"                
            Sequence = 5
        }        
        $MBRNumber ++
    })
    
    if ($Script:GUIActions.InstallOSFiles -ne $true){
        if ($SpaceProblems.Count -gt 0) {
            $SpaceProblems | ForEach-Object { Write-ErrorMessage -Message $_ }
            Write-ErrorMessage -Message "The disk or image is too small for the files selected. Make it (or these partitions) bigger and run the tool again."
            exit
        }
        return
    }
        
    $Script:GUICurrentStatus.PathstoRDBPartitions.ForEach({
        $MBRNumber = $_.MBRPartitionNumber
        $RDBDeviceName = $_.DeviceName
        $DestinationPath = "$($Script:GUIActions.OutputPath)\MBR\$MBRNumber\rdb\$RDBDeviceName"
        $HSTDestinationPath = if ($Script:GUIActions.OutputType -eq "Image") { "`"$DestinationPath`"" } else { $DestinationPath }
        $DriveName = If ($_.DefaultWorkbenchPartition -eq $true) {"System"} else {$_.VolumeName}
        $SourcePath = Join-PathMulti $Script:Settings.InterimAmigaDrives $DriveName -UseFullPath
        Test-FilesFitPartition -SourcePath $SourcePath -PartitionName "$RDBDeviceName ($DriveName)" -PartitionSizeBytes $_.PartitionSizeBytes
        #Write-debug "SourcePath is: $SourcePath DestinationPath is: $DestinationPath"
        Write-InformationMessage -Message "Adding commands for copying file(s) to $RDBDeviceName for Drive $DriveName"
        $Script:GUICurrentStatus.HSTImagerCommandstoProcess.WriteFilestoDisk += [PSCustomObject]@{
            Command = "fs copy `"$SourcePath\`*`" $HSTDestinationPath --makedir TRUE --recursive TRUE --uaemetadata UaeFsDb --force TRUE"                
            Sequence = 5
        }
            
    })  

    if ($SpaceProblems.Count -gt 0) {
        $SpaceProblems | ForEach-Object { Write-ErrorMessage -Message $_ }
        Write-ErrorMessage -Message "The disk or image is too small for the files selected. Make it (or these partitions) bigger, or select fewer packages, and run the tool again."
        exit
    }
   
}
