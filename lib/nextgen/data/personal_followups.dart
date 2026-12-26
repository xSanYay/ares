const personalFollowupsScript = 'personal_followups.py';

bool isPersonalFollowupsJob(Map<String, dynamic> job) =>
    job['script'] == personalFollowupsScript;

const personalFollowupSchedules = {
  10: '15 9-18 * * *',
  20: '15,45 9-18 * * *',
  30: '5,25,45 9-18 * * *',
  40: '0,15,30,45 9-18 * * *',
};
