library(DBI)
library(duckdb)
library(tidyverse)
library(rsample)
library(pROC)

# Functions ####

impute_missing_values <- function(data) {
  data %>%
    mutate(
      CNT_FAM_MEMBERS = replace_na(CNT_FAM_MEMBERS, median_fam_members),
      EXT_SOURCE_1 = replace_na(EXT_SOURCE_1, median_ext1),
      EXT_SOURCE_2 = replace_na(EXT_SOURCE_2, median_ext2),
      EXT_SOURCE_3 = replace_na(EXT_SOURCE_3, median_ext3),
      AMT_ANNUITY = replace_na(AMT_ANNUITY, median_annuity_amount),
      employment_years = replace_na(employment_years, 0),
      annuity_income_ratio = AMT_ANNUITY / na_if(AMT_INCOME_TOTAL, 0)
    )
}

# Establish connection to duckdb ####

con <- dbConnect(
  duckdb(),
  dbdir = "../SQL/credit_risk",
  read_only = TRUE
)

# Get predictor variables ####
# using SQL

df <- dbGetQuery(
  con,
  "
  SELECT
    SK_ID_CURR,
    TARGET, 
    age_years,
    CNT_CHILDREN,
    CNT_FAM_MEMBERS,
    employment_years,
    employment_not_applicable,
    NAME_INCOME_TYPE,
    AMT_INCOME_TOTAL,
    AMT_CREDIT,
    AMT_ANNUITY,
    credit_income_ratio,
    annuity_income_ratio,
    EXT_SOURCE_1,
    EXT_SOURCE_2,
    EXT_SOURCE_3,
    NAME_EDUCATION_TYPE,
    NAME_CONTRACT_TYPE,
    NAME_HOUSING_TYPE
  FROM applications_clean;
  "
)

# inspect dataframe ####

dim(df)
#307,511 records and 19 variables.

summary(df)
# nothing unusual that we haven't learnt from SQL. Some column averages are skewed due to outliers so I will prefer using the median during imputation.

# Data Split ####
set.seed(6767)

data_split <- initial_split(
  df,
  prop = 0.8,
  strata = TARGET
)

train_df <- training(data_split)
test_df <- testing(data_split)

# checking if our data is split neatly...

train_n_cols <- ncol(train_df)
train_n_rows <- nrow(train_df)
train_diff_rate <- mean(train_df$TARGET)

test_n_cols <- ncol(test_df)
test_n_rows <- nrow(test_df)
test_diff_rate <- mean(test_df$TARGET)

# Imputation of predictor variables ####

# get NA's per column + percentage
na_per_col <- colSums(is.na(train_df))
na_per_col_pc <- round(colMeans(is.na(train_df)) * 100,3)

# CNT_FAM_MEMBERS = 1 or nearly 0% of records
# employment_years missing = 44298 or 18.01% of records
# EXT_SOURCE_1 missing 138,698 or 56.38% of records
# EXT_SOURCE_2 missing  528 or 0.21% of records
# EXT_SOURCE_3 missing 48,848 or 19.86% of records
# AMT_ANNUITY / annuity_income_ratio are both missing 10 or nearly 0% of records

## Imputation per column ####
# preferring median imputation due to skewed averages...

# CNT_FAM_MEMBERS - impute median
# EXT_SOURCE_1 - impute median + missingness value
# EXT_SOURCE_2 - impute median
# EXT_SOURCE_3 - impute median + missingness value
# employment_years - replace NA's with 0s. invalid values are already accounted for with the 'employment_not_applicable' field
# AMT_ANNUITY - median imputation
# annuity_income_ratio - recalculate column after AMT_ANNUITY is imputed

## Calculating imputation values ####
median_fam_members <- median(train_df$CNT_FAM_MEMBERS, na.rm = TRUE)
median_ext1 <- median(train_df$EXT_SOURCE_1, na.rm = TRUE)
median_ext2 <- median(train_df$EXT_SOURCE_2, na.rm = TRUE)
median_ext3 <- median(train_df$EXT_SOURCE_3, na.rm = TRUE)
median_annuity_amount <- median(train_df$AMT_ANNUITY, na.rm = TRUE)

# Missingness weighting values for both train and test splits
train_df <- train_df %>%
  mutate(
    ext1_missing = as.integer(is.na(EXT_SOURCE_1)),
    ext3_missing = as.integer(is.na(EXT_SOURCE_3))
  )

test_df <- test_df %>%
  mutate(
    ext1_missing = as.integer(is.na(EXT_SOURCE_1)),
    ext3_missing = as.integer(is.na(EXT_SOURCE_3))
  )

## Applying imputed values to DF ####
train_df <- impute_missing_values(train_df)
test_df <- impute_missing_values(test_df)

## Quick validation... ####
validate_train <- colSums(is.na(train_df))
validate_test <- colSums(is.na(test_df))

# Categorical variables ####
# These are: NAME_INCOME_TYPE, NAME_EDUCATIOIN_TYPE, NAME_CONTRACT_TYPE, NAME_HOUSING_TYPE - all use the character data type.

# convert these into factors in the training set...
train_df <- train_df %>%
  mutate(across(
    where(is.character), as.factor
  ))

# factor same columns within test df into exactly the same corresponding levels.
test_df <- test_df %>%
  mutate(across(
    where(is.character),
    ~factor(.x, levels = levels(train_df[[cur_column()]]))
  ))

# Training a logistic regression model ####
# This is just a baseline model for assessing relationships and evaluating predictors...
# I don't expect amazing results.
logistic_model <- glm(
  TARGET ~ . - SK_ID_CURR,
  data = train_df,
  family = binomial(link = "logit")
)

# The objective here is to determine whether the model can identify higher-risk applicants it hasn't previously encountered.

test_df$predicted_probability <- predict(
  logistic_model,
  newdata = test_df,
  type = "response"
)

summary(test_df$predicted_probability)

test_df %>%
  select(SK_ID_CURR, TARGET, predicted_probability) %>%
  head(100)

# Generate predicted probabilities using the trained logistic regression model and unseen test data.
# These probabilities represent each applicant's estimated risk of experiencing repayment difficulties.

# Evaluating the model ####
# using ROC-AUC

roc_model <- roc(
  test_df$TARGET,
  test_df$predicted_probability,
  levels = c(0,1),
  direction = "<"
)

# The model achieved an ROC-AUC of 0.7339 on the unseen test data, reasonably discerning between applicants with and without repayment difficulties.

# For my own reference: an AUC of 0.5 indicates random discrimination, while 1 indicates perfect discrimination.

test_df$predicted_class <- ifelse(
  test_df$predicted_probability >= 0.10, 1, 0
)

## Confusion Matrix ####

table(
  Actual = test_df$TARGET,
  Predicted = test_df$predicted_class
)

# True negatives: 42,918
# False positives: 13,561
# False negatives: 2,135
# True positives: 2,889

precision <- 2889 / (2889 + 13561)
# = 17.6%

recall <- 2889 / (2889 + 2135)
# = 57.5%

# At a classification threshold of 10%, the model achieved a precision of 17.56% and recall of 57.50%.

# The model flagged 26.75% of test applicants while identifying 57.50% of repayment difficulty cases.

# Flagged applicants experienced repayment difficulties roughly 2.15x the overall test rate.

# This demonstrates potential value as a risk screening tool, although the high number of false positives limits its suitability for automated lending decisions.

# The 10% threshold was selected for demonstration purposes and has not been optimised.

# In the future I plan to develop a more sophisticated model.
