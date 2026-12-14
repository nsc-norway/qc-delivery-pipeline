#!/bin/bash

set -e

RUN="$1"

if [ -z "$RUN" ]
then
    echo "usage: script.sh RUN_FOLDER"
    exit 1
fi

# Reformat sample sheet
# Split Sample_ID into Sample_Project column, core Sample_ID and strip the UUID.
# Create expected file name for demux-runner
RUN_PATH=$( readlink -f $RUN )
RUN_ID=$( basename $RUN_PATH )

awk -F, '
BEGIN { OFS="," }

# Enter BCLConvert_Data section
/^\[BCLConvert_Data\][,]*\r?$/ {
    in_data=1
    print
    next
}

# Stop at the next section
in_data && /^\[/ { exit }

# Preserve everything before BCLConvert_Data
!in_data { print; next }

# Skip empty lines
/^[[:space:]]*$/ { next }

# Locate Sample_ID in column 1 (MiSeq) or 2 and update the header
$1 == "Sample_ID" || $2 == "Sample_ID" {
    sample_id_col = ($1 == "Sample_ID" ? 1 : 2)
    $sample_id_col = "Sample_ID" OFS "Sample_Project"
    print
    next
}

# Split Sample_ID into exactly three parts
{
    split($sample_id_col, parts, "_")
    $sample_id_col = parts[2] OFS parts[1]
    print
}
' "$RUN/SampleSheet.csv" > "$RUN/${RUN_ID:0:4}-${RUN_ID:4:2}-${RUN_ID:6:2}_SampleSheet_NSC_AllLanes.csv"


SIF=/boston/common/sapio/sapio-sequencingfiles/registry.gitlab.com-genomedx-labautomation-sapio-sequencingfiles-main-1.0.0.sif

MAKE_ANALYSIS_COMMAND=(
    singularity exec -B /boston/nsc-prod $SIF \
        demux-runner \
            init-job \
            --defaults-json /boston/nsc-prod/scripts/qc-delivery-pipeline/redemultiplexing/demux-runner-defaults-ali.json \
            "$RUN"
)

printf "Running demux-runner init-job:\n> "
printf '%q ' "${MAKE_ANALYSIS_COMMAND[@]}"
echo ""

JSON=$("${MAKE_ANALYSIS_COMMAND[@]}")

echo "JSON:"
echo "$JSON"


# Create job file. Interactive demux-runner wizard.
JOB_FILE=$( echo $JSON | jq -r '.job_file' )

# Run the submit command. At the moment, the submission is not actually working.
# We just want to generate the analysis directory, script and sample sheet. Then the
# submission is done manually after the sample sheet has been edited by the user.
if [ -n "$JOB_FILE" ]
then
    echo "Creating analysis directory..."

    OUTPUT_COMMAND=(singularity exec -B /boston/nsc-prod "$SIF" \
        demux-runner \
            submit \
            "$JOB_FILE")

    printf "Running demux-runner submit:\n> "
    printf '%q ' "${OUTPUT_COMMAND[@]}"
    echo ""
    EXIT_CODE=0
    OUTPUT=$("${OUTPUT_COMMAND[@]}" 2>&1) || EXIT_CODE=$?

    if [[ "$OUTPUT" == *"Wrote SLURM script"* ]]
    then
        SCRIPT_PATH=$(echo "$OUTPUT" | awk '/Wrote SLURM script/ {print $NF;}')

        echo ""
        echo "1. Edit sample sheet in directory of SLURM script if necessary."
        echo "2. Submit from RUN FOLDER:"
        echo "   cd $RUN_PATH && sbatch $(realpath -s --relative-to="$RUN_PATH" "$SCRIPT_PATH")"
    else
        echo "Command exit code: $EXIT_CODE"
        echo "Command output:"
        echo "$OUTPUT"
    fi
fi